package xyz.i4o.uni.launcher.integration;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.media.MediaMetadata;
import android.media.browse.MediaBrowser;
import android.media.session.MediaController;
import android.media.session.MediaSession;
import android.media.session.MediaSessionManager;
import android.media.session.PlaybackState;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Message;
import android.os.Messenger;
import android.os.SystemClock;
import org.json.JSONObject;
import org.json.JSONArray;
import xyz.i4o.uni.launcher.core.MediaSourcePolicy;
import xyz.i4o.uni.launcher.core.MediaTextRetention;
import xyz.i4o.uni.launcher.core.OemMediaMetadata;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;
import xyz.i4o.uni.launcher.core.SteeringKeyPolicy;
import xyz.i4o.uni.launcher.core.MediaEffectTracker;
import xyz.i4o.uni.launcher.integration.lyrics.LyricCast;
import xyz.i4o.uni.launcher.integration.lyrics.LyricCatalog;
import java.util.HashMap;
import java.util.Map;
import xyz.i4o.uni.launcher.integration.lyrics.LyricOffset;
import xyz.i4o.uni.launcher.integration.lyrics.LyricTimelineProvider;
import xyz.i4o.uni.launcher.integration.lyrics.EmbeddedLyricReader;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.util.Base64;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.LinkedHashMap;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.util.List;
import java.util.ArrayList;

/** Standard MediaSession is explicitly labeled; OEM source parity still needs car verification. */
public final class MediaAdapter {
    private final Context context;
    private final MediaSessionManager manager;
    private final MediaSession steeringSession;
    private final SteeringKeyBridge steeringKeys;
    private final SteeringKeyPolicy.Debounce steeringDedupe=new SteeringKeyPolicy.Debounce();
    /** 仪表（DIM）自带媒体控件那条链路：只写状态/时长，按键从仪表收回来。 */
    private final DimMediaBridge dim;
    /** 传输控制「说成功但没动」的记账：下一次同类按键直接换执行器。 */
    private final MediaEffectTracker effects=new MediaEffectTracker();
    /** 设置页「仪表媒体通道」的开关，默认关：写仪表是可选项，先看着仪表再打开。 */
    private volatile boolean dimClusterEnabled;
    /** 桌面没在观察会话时到达的按键数，只做诊断。 */
    private int idleDrops;
    /** 设置页「方向盘控制音乐」的开关，默认开。关掉后不接原车输入、也不处理任何方控键。 */
    private volatile boolean steeringEnabled=true;
    /** 设置页「仪表同步」的开关，默认开。关掉后不再向原车媒体中心注册/上报。 */
    private volatile boolean instrumentEnabled=true;
    private final SteeringKeyInjector injector;
    private final KugouKeyRelay kugou;
    /** 注入下去的键会从原车输入回调或标准会话再回来一次：这个窗口内同一动作只认第一次。 */
    private static final long INJECT_ECHO_MS=250;
    private long lastInjectAt=Long.MIN_VALUE/2;
    private String lastInjectKind="";
    private final OfficialMediaBridge officialBridge;
    private final ComponentName listener;
    private final Runnable changed;
    private final NeteaseMediaAdapter netease;
    /** 「收藏 / 播放模式」的执行层：能力探测、状态下发与回报校正。 */
    private final MediaActionBridge actions;
    private final LyricsResolver lyrics;
 private final LyricTimelineProvider timeline;
    private final Handler handler=new Handler(Looper.getMainLooper());
    private MediaController controller;
    private boolean authorized;
    /** Whether the session listener is currently registered; see {@link #started()}. */
    private boolean started;
    private String preferred="auto";
    private String lastSource="";
    /** 仪表音源锁定状态：-1 跟随自动，6 锁定在线音乐（拒绝蓝牙串台），2 主动切到蓝牙。 */
    private static final int CLUSTER_SOURCE_AUTO=-1;
    private static final long ONLINE_SWITCH_GRACE_MS=6000;
    private static final long ONLINE_COLD_LAUNCH_GRACE_MS=20_000;
    private static final long ONLINE_ACTION_GRACE_MS=3500;
    private static final long ONLINE_SELECT_ECHO_GUARD_MS=1500;
    private static final long OEM_PAUSE_SETTLE_MS=140;
    private static final long OEM_AUDIO_PREEMPT_HOLD_MS=220;
    private static final long OEM_DEFEND_DEBOUNCE_MS=350;
    private static final long ONLINE_PLAY_STARTUP_GUARD_MS=900;
    private static final long USER_PAUSE_GRACE_MS=2000;
    private static final long OEM_POLL_ONLINE_SETTLE_MS=250;
    private static final long OEM_POLL_MS=1000;
    private static final long BLUETOOTH_SWITCH_GRACE_MS=2500;
    private final AudioManager audioManager;
    private final AudioManager.OnAudioFocusChangeListener oemPreemptFocusListener=focusChange->{};
    private AudioFocusRequest oemPreemptFocusRequest;
    private boolean oemPreemptFocusHeld;
    private final Runnable releasePreemptFocus=this::abandonOemPreemptFocus;
    private int clusterSourceLock=CLUSTER_SOURCE_AUTO;
    private boolean nativeBluetoothOwned;
    private boolean onlineAudioIntended;
    private long lastSelectOnlineAt=Long.MIN_VALUE/2;
    private long lastOnlineActionAt=Long.MIN_VALUE/2;
    private long lastOnlinePlayDispatchAt=Long.MIN_VALUE/2;
    private long lastUserPauseAt=Long.MIN_VALUE/2;
    private long lastOemDefendAt=Long.MIN_VALUE/2;
    private long lastSelectBluetoothAt=Long.MIN_VALUE/2;
    private String pendingOnlineLaunchPackage="";
    // Read by the OEM worker before running a command queued on the main thread.
    private volatile int playbackGeneration;
    private final Runnable oemPoll=new Runnable(){
        public void run(){
            if(!shouldPollOemPlayback())return;
            officialBridge.refreshOemPlayback(true);
            if(isOnlineLocked()&&onlineAudioIntended
                    &&(SystemClock.elapsedRealtime()-lastSelectOnlineAt)>=OEM_POLL_ONLINE_SETTLE_MS){
                OfficialMediaBridge.OemPlayback oem=officialBridge.latestOemPlayback();
                boolean defendOem=oem!=null&&isConfirmedOemPlayback(oem,isWithinOnlineGrace());
                boolean defendSession=hasPlayingCompetingOemSession();
                if(defendOem||defendSession){
                    UniLog.i(LogTags.MEDIA,"锁定在线音乐期间检测到原车或竞争音源仍在播放，重新压制并重申在线焦点",
                            "oemSourceType",oem!=null?oem.sourceType:-1,"oemPackage",oem!=null?oem.packageName:"",
                            "sessionPlaying",defendSession,"oemPlaying",defendOem);
                    defendOnlineAgainstOemPlayback();
                }
            }
            handler.postDelayed(this,OEM_POLL_MS);
        }
    };
    private boolean shouldPollOemPlayback(){
        return started&&(isUsbActive()||isOnlineLocked()||isOemOnlineSelected()
                ||(controller!=null&&MediaSourcePolicy.isOemMultimediaPackage(controller.getPackageName())));
    }
    private void syncOemPoll(){
        handler.removeCallbacks(oemPoll);
        if(shouldPollOemPlayback()){
            if(isUsbActive()||isOemOnlineSelected()
                    ||(controller!=null&&MediaSourcePolicy.isOemMultimediaPackage(controller.getPackageName()))){
                officialBridge.refreshOemPlayback(false);
            }
            handler.postDelayed(oemPoll,OEM_POLL_MS);
        }
    }
    private final android.content.SharedPreferences lastTrackPrefs;
    private final android.content.SharedPreferences sourcePrefs;
    private static final long BOOT_MEDIA_WINDOW_MS=60_000;
    private final String bootSource;
    private final String bootOnlineSource;
    private final int bootSourceType;
    private final boolean bootWasPlaying;
    private boolean bootRestore=true;
    private boolean bootResumeAllowed;
    private boolean bootLaunchAttempted;
    private boolean bootPlaybackPending;
    private int savedSourceType;
    private String savedSource;
    private boolean bootSourceWasActive;
    private final Runnable finishBootRestore=this::endBootRestore;
    private void endBootRestore(){
        cancelBootRestore();
        if(started){choose();changed.run();}
    }
    private String savedTrackKey="";
    private long lastTrackWriteAt;
    private final MediaTextRetention retainedTrack=new MediaTextRetention();
    private Bitmap lastCover;
    private String coverData="";
    private boolean artworkDirty=true;
    private boolean steeringMetaDirty=true;
    private JSONArray activeSources=new JSONArray();
    private final List<MediaController> observed=new ArrayList<>();
    private final Map<MediaController,MediaController.Callback> observedCallbacks=new HashMap<>();
    private static final ComponentName WECARFLOW_BROWSER_SERVICE=new ComponentName(
            MediaSourcePolicy.WECARFLOW_PACKAGE,"com.tencent.wecarflow.player.MediaPlaybackService");
    private static final ComponentName WECARFLOW_WIDGET_SERVICE=new ComponentName(
            MediaSourcePolicy.WECARFLOW_PACKAGE,"com.tencent.wecarflow.launcherwidget.UpdateWidgetService");
    private static final int WECARFLOW_CMD_NEXT=1001;
    private static final int WECARFLOW_CMD_PREVIOUS=1002;
    private static final int WECARFLOW_CMD_PLAY=1003;
    private static final int WECARFLOW_CMD_PAUSE=1004;
    private MediaBrowser wecarflowBrowser;
    private MediaController wecarflowController;
    private boolean wecarflowBrowserConnecting;
    private String pendingWecarflowAction="";
    private Messenger wecarflowWidgetMessenger;
    private ServiceConnection wecarflowWidgetConnection;
    private boolean wecarflowWidgetBinding;
    private int pendingWecarflowWidgetWhat=-1;
    /** The package of the session that is currently selected (logging only). */
    private String loggedSource="";
    /** Whether the mirrored steering session is active (logging only). */
    private boolean steeringActive;
    /** The lyric source last reported (logging only): the snapshot runs on
     *  every tick, so the change is logged once and not per tick. */
    private String lastLyricSource="";
    private String lastLyricTrack="";
    /** Resolved once per source package: an OEM player can publish a session
     *  without a launcher entry, and then the UI has no app row to read a label
     *  from. Cached so a position tick never costs an IPC. */
    private String labelPackage,labelValue="";
    /** A transport callback can be accepted then ignored by a background player.
     * Remember only a play request; pause cancels the wake check. */
    private static final long PLAY_CONFIRM_MS=800;
    /** A wheel source selection must not launch an app; retry its live session. */
    private static final long ONLINE_SWITCH_RETRY_MS=400;
    private static final int ONLINE_SWITCH_RETRIES=16;
    private Object pendingPlayToken;
    private String pendingPlaySource="";
    private int pendingPlayStage;
    private final Runnable playFallback=new Runnable(){
        public void run(){
            Object token=pendingPlayToken;if(token==null)return;
            PlaybackState state=controller==null?null:controller.getPlaybackState();
            boolean sameSession=controller!=null&&token.equals(controller.getSessionToken())
                    &&pendingPlaySource.equals(controller.getPackageName());
            if(!sameSession||(state!=null&&state.getState()==PlaybackState.STATE_PLAYING)){
                clearPlayFallback();return;
            }
            // Buffering/connecting is genuine progress from a live receiver.
            if(state!=null&&(state.getState()==PlaybackState.STATE_BUFFERING
                    ||state.getState()==PlaybackState.STATE_CONNECTING)){
                clearPlayFallback();return;
            }
            if(pendingPlayStage==0){
                // 第一层补偿：重发一次 play，再走系统媒体键。
                //
                // 这一步以前是 launchSource()，等于「点了播放没立刻响，就把播放器
                // 整个拉到桌面前面」—— 导航看不见了，用户只是想续播。媒体键落到
                // 的是 MediaButtonReceiver（广播/服务），播放器自己决定要不要露脸，
                // 桌面这边不会被抢走。
                pendingPlayStage=1;
                sendPlay(controller);
                if(MediaSourcePolicy.shouldAllowGlobalKeyRelay(pendingPlaySource,isOnlineLocked(),context.getPackageName())){
                    relayKey("play");
                }
                handler.postDelayed(this,PLAY_CONFIRM_MS);return;
            }
            clearPlayFallback();
        }
    };
    private MediaController onlineSwitchController;
    private String onlineSwitchSource="";
    private int onlineSwitchAttempts;
    private final Runnable onlineSwitchRetry=new Runnable(){
        public void run(){
            MediaController target=onlineSwitchController;
            if(target==null)return;
            PlaybackState state=target.getPlaybackState();
            if(state!=null&&state.getState()==PlaybackState.STATE_PLAYING){clearOnlineSwitch(true);return;}
            if(onlineSwitchAttempts++>=ONLINE_SWITCH_RETRIES){clearOnlineSwitch(false);return;}
            if(state==null||(state.getState()!=PlaybackState.STATE_BUFFERING
                    &&state.getState()!=PlaybackState.STATE_CONNECTING))dispatchOnlinePlay(target);
            handler.postDelayed(this,ONLINE_SWITCH_RETRY_MS);
        }
    };
    private String sourceLabel(String pkg){
        if(pkg==null)return "";
        if(isUsbActive()&&MediaSourcePolicy.isOemMultimediaPackage(pkg))return "USB 音乐";
        if(pkg.equals(labelPackage))return labelValue;
        labelPackage=pkg;labelValue="";
        try{
            android.content.pm.PackageManager pm=context.getPackageManager();
            CharSequence label=pm.getApplicationLabel(pm.getApplicationInfo(pkg,0));
            if(label!=null)labelValue=label.toString();
        }catch(Exception ignored){
            // The lookup happens once per package, so the raw failure is
            // worth keeping: the app row would show no label at all.
            UniLog.w(LogTags.MEDIA,"播放器名称取不到","package",pkg,"error",ignored.getClass().getSimpleName(),"reason",String.valueOf(ignored.getMessage()));
        }
        return labelValue;
    }
    public void setPreferredPackage(String value){
        String next=value==null||value.isEmpty()||MediaSourcePolicy.isCallSession(value)?"auto":value;
        String previous=preferred;
        boolean explicitSwitch=started&&!next.equals(previous);
        if(started&&next.equals(previous))return;
        if(started){
            cancelBootRestore();
            cancelPendingPlayback();
        }
        preferred=next;
        if(MediaSourcePolicy.isBluetoothSource(preferred)){
            clusterSourceLock=DimMediaBridge.SOURCE_BLUETOOTH;
            lastSelectBluetoothAt=SystemClock.elapsedRealtime();
            onlineAudioIntended=false;
            nativeBluetoothOwned=false;
            officialBridge.setNativeBluetoothOwned(false);
            officialBridge.setOnlineLocked(false);
        }else if(isOnlinePlayer(preferred)){
            if(explicitSwitch)pauseCompetingSourcesForOnline();
            nativeBluetoothOwned=false;
            officialBridge.setNativeBluetoothOwned(false);
            clusterSourceLock=DimMediaBridge.SOURCE_ONLINE;
            lastSelectOnlineAt=SystemClock.elapsedRealtime();
            onlineAudioIntended=true;
            persistLastOnlineSource(preferred);
            officialBridge.setOnlineLocked(true);
        }else if(MediaSourcePolicy.isOemMultimediaPackage(preferred)){
            if(explicitSwitch)pauseCompetingSourcesForOemOnline();
            nativeBluetoothOwned=false;
            officialBridge.setNativeBluetoothOwned(false);
            clusterSourceLock=DimMediaBridge.SOURCE_ONLINE;
            lastSelectOnlineAt=SystemClock.elapsedRealtime();
            onlineAudioIntended=false;
            persistLastOnlineSource(preferred);
            officialBridge.setOnlineLocked(false);
            officialBridge.yieldToNativeSource();
            officialBridge.refreshOemPlayback(true);
            if(started&&MediaSourcePolicy.WECARFLOW_PACKAGE.equals(preferred))ensureWecarflowBrowserConnected();
        }else if("auto".equals(preferred)){
            nativeBluetoothOwned=false;
            officialBridge.setNativeBluetoothOwned(false);
            boolean preserveBootOnline=!started&&bootRestore
                    &&bootSourceType==DimMediaBridge.SOURCE_ONLINE&&isOnlinePlayer(bootOnlineSource);
            if(preserveBootOnline){
                clusterSourceLock=DimMediaBridge.SOURCE_ONLINE;
                lastSelectOnlineAt=SystemClock.elapsedRealtime();
                persistLastOnlineSource(bootOnlineSource);
                officialBridge.setOnlineLocked(true);
            }else{
                clusterSourceLock=CLUSTER_SOURCE_AUTO;
                onlineAudioIntended=false;
                officialBridge.setOnlineLocked(false);
            }
        }else{
            officialBridge.setOnlineLocked(shouldBridgeLockOnline());
        }
        if(started){
            choose();
            syncOemPoll();
            changed.run();
        }else{
            start();
        }
    }
    private boolean isOnlineLocked(){
        return clusterSourceLock==DimMediaBridge.SOURCE_ONLINE
            ||MediaSourcePolicy.isExplicitSelectableOnline(preferred,context.getPackageName());
    }
    private boolean isOemOnlineSelected(){
        if(MediaSourcePolicy.isOemMultimediaPackage(preferred))return true;
        return clusterSourceLock==DimMediaBridge.SOURCE_ONLINE
            &&MediaSourcePolicy.isOemMultimediaPackage(lastTrackPrefs.getString("lastOnlineSource",""))
            &&!isExplicitThirdPartyOnline()
            &&!isThirdPartyOnlineSwitchInFlight();
    }
    private boolean shouldBridgeLockOnline(){
        return isOnlineLocked()&&!isOemOnlineSelected();
    }
    private boolean isExplicitThirdPartyOnline(){
        return MediaSourcePolicy.isExplicitOnline(preferred,context.getPackageName());
    }
    private boolean isThirdPartyOnlineSwitchInFlight(){
        return (onlineSwitchController!=null&&isOnlinePlayer(onlineSwitchSource))
            ||(!pendingOnlineLaunchPackage.isEmpty()&&isOnlinePlayer(pendingOnlineLaunchPackage));
    }
    private int currentOemSourceTypeForCheck(){
        OfficialMediaBridge.OemPlayback oem=officialBridge.latestOemPlayback();
        if(oem!=null&&oem.available)return oem.sourceType;
        if(isOemOnlineSelected())return DimMediaBridge.SOURCE_ONLINE;
        if(isExplicitThirdPartyOnline()||isThirdPartyOnlineSwitchInFlight())return 0;
        return DimMediaBridge.SOURCE_ONLINE;
    }
    private boolean shouldSuppressOemMultimedia(int oemSourceType){
        return MediaSourcePolicy.shouldSuppressOemMultimedia(
            isOnlineLocked(),isOemOnlineSelected(),isExplicitThirdPartyOnline(),
            isThirdPartyOnlineSwitchInFlight(),oemSourceType);
    }
    private boolean isUsbActive(){
        return MediaSourcePolicy.isUsbSource(clusterSourceLock)
            ||(bootRestore&&"auto".equals(preferred)&&MediaSourcePolicy.isUsbSource(bootSourceType));
    }
    private boolean isWithinOnlineGrace(){
        long now=SystemClock.elapsedRealtime();
        boolean coldBootOnline=bootRestore&&clusterSourceLock==DimMediaBridge.SOURCE_ONLINE
            &&!bootSourceWasActive&&(now-lastSelectOnlineAt)<ONLINE_COLD_LAUNCH_GRACE_MS;
        return onlineSwitchController!=null
            ||(!pendingOnlineLaunchPackage.isEmpty()&&(now-lastSelectOnlineAt)<ONLINE_COLD_LAUNCH_GRACE_MS)
            ||coldBootOnline
            ||(now-lastSelectOnlineAt)<ONLINE_SWITCH_GRACE_MS
            ||(now-lastOnlineActionAt)<ONLINE_ACTION_GRACE_MS;
    }
    private boolean isWithinOnlineEchoGuard(){
        return onlineSwitchController!=null
            ||!pendingOnlineLaunchPackage.isEmpty()
            ||(SystemClock.elapsedRealtime()-lastSelectOnlineAt)<ONLINE_SELECT_ECHO_GUARD_MS;
    }
    private static boolean isActivelyPlaying(String pkg,PlaybackState p){
        if(p==null)return false;
        int state=p.getState();
        if(state==PlaybackState.STATE_PLAYING)return true;
        // 在线音乐切歌缓冲期间短暂处于 BUFFERING/CONNECTING，仍视为当前正在播的在线源，
        // 避免蓝牙在这几百毫秒内趁机抢占焦点导致仪表随机串台。
        return !MediaSourcePolicy.isBluetoothSource(pkg)
            &&(state==PlaybackState.STATE_BUFFERING||state==PlaybackState.STATE_CONNECTING);
    }
    private MediaController.Callback createSessionCallback(final MediaController source){
        return new MediaController.Callback(){
            @Override public void onMetadataChanged(MediaMetadata m){
                boolean selected=controller!=null&&controller.getSessionToken().equals(source.getSessionToken());
                if(selected&&effects.observe(fingerprint()))UniLog.i(LogTags.MEDIA,"传输控制已落地","source",controller==null?"":controller.getPackageName());
                if(MediaSourcePolicy.isBluetoothSource(source.getPackageName())&&!selected){
                    if(isOnlineLocked()||(controller!=null&&isOnlinePlayer(controller.getPackageName())&&isActivelyPlaying(controller.getPackageName(),controller.getPlaybackState()))){
                        officialBridge.defendOnlineSource();
                    }
                    choose();changed.run();
                    return;
                }
                if(selected){
                    artworkDirty=true;steeringMetaDirty=true;
                    // 仅在曲目切换、封面真正变化或首次补齐时通知原车刷新 URI：metadata 会频繁回调，
                    // 同图反复递增版本会导致原车重复落盘下载。
                    syncArtworkMetadata(m,false);
                    noteMetadata(m);
                }
                choose();changed.run();
            }
            // choose() already synchronizes the selected source, including switches.
            @Override public void onPlaybackStateChanged(PlaybackState s){
                boolean selected=controller!=null&&controller.getSessionToken().equals(source.getSessionToken());
                if(selected&&effects.observe(fingerprint()))UniLog.i(LogTags.MEDIA,"传输控制已落地","source",controller==null?"":controller.getPackageName());
                String pkg=source.getPackageName();
                if(selected&&isSelectableOnlinePlayer(pkg)){
                    if(s!=null&&s.getState()==PlaybackState.STATE_PLAYING){
                        onlineAudioIntended=true;
                    }else if(s!=null&&(s.getState()==PlaybackState.STATE_PAUSED||s.getState()==PlaybackState.STATE_STOPPED)
                            &&isOnlineLocked()&&!hasConfirmedCompetingPlayback()
                            &&(SystemClock.elapsedRealtime()-lastOnlinePlayDispatchAt)>=ONLINE_PLAY_STARTUP_GUARD_MS){
                        onlineAudioIntended=false;
                    }
                }
                if(!selected&&MediaSourcePolicy.isCompetingOemPackage(pkg)){
                    boolean onlineActive=controller!=null&&isSelectableOnlinePlayer(controller.getPackageName())
                            &&isActivelyPlaying(controller.getPackageName(),controller.getPlaybackState());
                    boolean playingNow=s!=null&&s.getState()==PlaybackState.STATE_PLAYING;
                    if(MediaSourcePolicy.isOemMultimediaPackage(pkg)&&playingNow){
                        if(shouldSuppressOemMultimedia(currentOemSourceTypeForCheck())){
                            pauseController(source);
                            defendOnlineAgainstOemPlayback();
                        }
                    }else if(MediaSourcePolicy.isBluetoothSource(pkg)&&(isOnlineLocked()||onlineActive)){
                        if(playingNow){
                            pauseController(source);
                            if(!isOemOnlineSelected())officialBridge.defendOnlineSource();
                        }
                    }
                }
                choose();changed.run();
            }
            @Override public void onExtrasChanged(Bundle extras){
                if(controller!=null&&controller.getSessionToken().equals(source.getSessionToken())){
                    syncSteeringSession();changed.run();
                }
            }
            // 「收藏 / 播放模式」有自己专属的会话回调：那个回调只跟着**选中**的会话走，
            // 共用这个回调会把别的播放器的评分也当成当前曲目的收藏态。
            @Override public void onSessionDestroyed(){
                try{select(manager.getActiveSessions(listener));}catch(SecurityException e){authorized=false;select(null);}
                changed.run();
            }
        };
    }
    private final MediaSessionManager.OnActiveSessionsChangedListener sessions=new MediaSessionManager.OnActiveSessionsChangedListener(){
        public void onActiveSessionsChanged(List<MediaController> list){select(list);changed.run();}
    };
    public MediaAdapter(Context context,Runnable changed){
        this.context=context;this.changed=changed;netease=new NeteaseMediaAdapter(changed);actions=new MediaActionBridge(context,changed);
        manager=(MediaSessionManager)context.getSystemService(Context.MEDIA_SESSION_SERVICE);
        audioManager=(AudioManager)context.getSystemService(Context.AUDIO_SERVICE);
        lastTrackPrefs=context.getSharedPreferences("uni_last_track",Context.MODE_PRIVATE);
        lastSource=lastTrackPrefs.getString("source", "");
        sourcePrefs=context.getSharedPreferences("uni_media_source",Context.MODE_PRIVATE);
        savedSource=sourcePrefs.getString("package","");
        savedSourceType=sourcePrefs.getInt("type",CLUSTER_SOURCE_AUTO);
        bootSourceType=savedSourceType;
        bootSource=savedSource.isEmpty()&&savedSourceType==CLUSTER_SOURCE_AUTO?lastSource:savedSource;
        bootWasPlaying=sourcePrefs.getBoolean("playing",false);
        String savedOnlinePref=lastTrackPrefs.getString("lastOnlineSource","");
        if(!isSelectableOnlinePlayer(savedOnlinePref)&&isOnlinePlayer(lastSource))savedOnlinePref=lastSource;
        String resolvedBootOnline=isOnlinePlayer(bootSource)?bootSource
                :(bootSourceType==DimMediaBridge.SOURCE_ONLINE?savedOnlinePref:"");
        bootOnlineSource=isOnlinePlayer(resolvedBootOnline)?resolvedBootOnline:"";
        if(SystemClock.elapsedRealtime()>=BOOT_MEDIA_WINDOW_MS)bootRestore=false;
        else handler.postDelayed(finishBootRestore,BOOT_MEDIA_WINDOW_MS-SystemClock.elapsedRealtime());
        lyrics=new LyricsResolver(new File(context.getFilesDir(),"media-lyrics"),changed);
        // The catalogue answers on a worker thread a second or two later. Until now nothing
        // re-ran the snapshot on arrival, so the card kept the empty state it painted while the
        // request was in flight until some unrelated playback event happened — the "song is
        // playing but no lyrics ever appear" report. Hop to the main thread and republish.
        timeline=new LyricTimelineProvider(new File(context.getFilesDir(),"lyric-timeline"),
                ()->handler.post(changed));
        listener=new ComponentName(context,MediaAccessService.class);
        officialBridge=new OfficialMediaBridge(context,(action,source)->{
            if("select-online".equals(action))return selectOnline(source)||resumeOnlineSource();
            if("select-native".equals(action)){
                int type=Integer.parseInt(source);
                if(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(
                        type,isOnlineLocked(),isWithinOnlineEchoGuard())){
                    UniLog.i(LogTags.MEDIA,"在线音乐锁定中，忽略原车音源抢占并重新压制","type",type);
                    defendOnlineAgainstOemPlayback();
                    return true;
                }
                if(type==DimMediaBridge.SOURCE_BLUETOOTH&&!nativeBluetoothOwned){
                    return selectBluetooth();
                }
                followNativeSource(type,type==DimMediaBridge.SOURCE_BLUETOOTH);
                return false;
            }
            if(controller==null){
                if("play".equals(action)||"toggle-play".equals(action))return onSteeringAction("oem",action);
                return false;
            }
            if(!source.equals(controller.getPackageName()))return false;
            // 原车媒体中心的传输回调也算一条外部通道：和方控输入回调折叠，
            // 同一次按键不会既被输入通道切一次、又被媒体中心切回去。
            if("play".equals(action)||"pause".equals(action)||"next".equals(action)||"previous".equals(action)){
                onSteeringAction("oem",action);return true;
            }
            return command(action);
        },changed);
        String activeOnlineSource=!bootOnlineSource.isEmpty()?bootOnlineSource:(isOnlinePlayer(savedOnlinePref)?savedOnlinePref:"");
        officialBridge.setOnlineSource(activeOnlineSource);
        if(bootRestore&&bootSourceType==DimMediaBridge.SOURCE_ONLINE&&isOnlinePlayer(bootOnlineSource)){
            clusterSourceLock=DimMediaBridge.SOURCE_ONLINE;
            lastSelectOnlineAt=SystemClock.elapsedRealtime();
            persistLastOnlineSource(bootOnlineSource);
            officialBridge.setOnlineLocked(true);
        }
        steeringSession=new MediaSession(context,"UNI steering media bridge");
        steeringSession.setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS|MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS);
        steeringSession.setCallback(new MediaSession.Callback(){
            // 标准会话回调同样走外部通道：系统媒体键路由和原车派发的是同一次按键。
            @Override public void onPlay(){onSteeringAction("session","play");}
            @Override public void onPause(){onSteeringAction("session","pause");}
            @Override public void onSkipToNext(){onSteeringAction("session","next");}
            @Override public void onSkipToPrevious(){onSteeringAction("session","previous");}
            @Override public void onSeekTo(long position){command("seek",position);}
        },handler);
        steeringKeys=new SteeringKeyBridge(context,(action,keyCode)->{
            // 中控那颗圆键（带指纹）由 VHAL 注入 KEYCODE_HOME，被原车输入派发层截住；
            // 我们把它申请回来了，所以「回桌面」在这里落地，不进媒体动作。
            if(SteeringKeyPolicy.isHome(action)){xyz.i4o.uni.launcher.MainActivity.requestHomeFirst("input");return;}
            onSteeringAction("input",action,keyCode);
        });
        dim=new DimMediaBridge(context,new DimMediaBridge.Sink(){
            @Override public void onDimKey(String action){
                // 仪表上按的播放键和方控是同一件事：走同一条外部通道，靠通道折叠去重。
                onSteeringAction("dim",action);
            }
            @Override public void onDimSource(int sourceType){
                // 仪表把音源切成在线音乐：锁定在线音乐源并暂停蓝牙，切回/抢回当前在线播放器焦点；
                // 仪表主动切到蓝牙音乐：解除在线锁定并交回蓝牙会话。
                if(sourceType==DimMediaBridge.SOURCE_ONLINE){
                    resumeOnlineSource();
                }else if(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(
                        sourceType,isOnlineLocked(),isWithinOnlineEchoGuard())){
                    UniLog.i(LogTags.MEDIA,"在线音乐锁定中，忽略仪表音源抢占并重新压制","type",sourceType);
                    defendOnlineAgainstOemPlayback();
                }else if(sourceType==DimMediaBridge.SOURCE_BLUETOOTH&&!nativeBluetoothOwned){
                    selectBluetooth();
                }else{
                    followNativeSource(sourceType,false);
                }
                changed.run();
            }
        });
        injector=new SteeringKeyInjector(context);
        kugou=new KugouKeyRelay(context);
    }
    public void start(){
        stop();
        UniLog.enter(LogTags.MEDIA,"media/session","action","bind");
        started=true;
        try{manager.addOnActiveSessionsChangedListener(sessions,listener,handler);select(manager.getActiveSessions(listener));authorized=true;
            UniLog.done(LogTags.MEDIA,"media/session","authorized",true,"sessions",observed.size());}
        catch(SecurityException e){authorized=false;select(null);
            UniLog.fail(LogTags.MEDIA,"media/session","reason","media-access-not-authorized","error",e.getClass().getSimpleName());}
        officialBridge.startReader();
        officialBridge.start();
        syncOemPoll();
        steeringDedupe.reset();
        effects.clear();
        UniLog.d(LogTags.MEDIA,"媒体适配启动","steering",steeringEnabled,"dim",dimClusterEnabled);
        // 方控开关关着时不接原车输入通道：方向盘键原样留给原车，桌面完全不参与。
        if(steeringEnabled)steeringKeys.start();
        if(dimClusterEnabled)dim.start();
    }
    /** 设置页「方向盘控制」：默认开。关掉即反注册原车输入，之后到达的键一律不处理。 */
    public void setSteeringEnabled(boolean enabled){
        steeringEnabled=enabled;
        if(!enabled)steeringKeys.stop();
        else if(started)steeringKeys.start();
    }
    /**
     * 设置页「仪表同步」：默认开。关掉即反注册并解绑原车媒体中心，仪表跟回原车播放器，
     * 桌面不再往上写曲目、封面和进度；重新打开按当前音源重新注册。
     */
    public void setInstrumentEnabled(boolean enabled){
        instrumentEnabled=enabled;
        officialBridge.setEnabled(enabled);
    }
    /**
     * 设置页「仪表媒体通道」：默认关。
     *
     * <p>关掉时一次都不往仪表写，仪表继续跟原车播放器；打开后接上
     * {@code DimInteraction.getMediaInteraction()}，写播放状态与时长，并把仪表上按的
     * 播放键收回桌面（这条路和原车媒体中心是两条链路，所以单独一个开关）。
     */
    public void setDimClusterEnabled(boolean enabled){
        dimClusterEnabled=enabled;
        if(enabled)dim.start();
        else dim.stop();
    }

    /**
     * True while the adapter is observing sessions.
     *
     * <p>Publishing a snapshot is not the same thing as being subscribed: a surface that paints
     * outside the launcher window (the lyric cast on the cluster display) has to know whether
     * it needs to start the adapter itself, because the launcher only starts it while a Flutter
     * listener exists.
     */
    public boolean started(){
        return started;
    }
    /** Called only by the user's boot autoplay setting. Wait for the exact saved live session. */
    public void allowBootResume(boolean allowed){
        if(!allowed){
            bootResumeAllowed=false;
            if(bootPlaybackPending)cancelPendingPlayback();
            return;
        }
        if(!bootRestore||bootSourceWasActive)return;
        bootResumeAllowed=true;
        if(started)maybeResumeBootSource();
    }
    private void cancelBootRestore(){
        bootRestore=false;
        bootResumeAllowed=false;
        handler.removeCallbacks(finishBootRestore);
        if(bootPlaybackPending)cancelPendingPlayback();
    }
    private void persistLastOnlineSource(String pkg){
        if(!isSelectableOnlinePlayer(pkg))return;
        if(!pkg.equals(lastTrackPrefs.getString("lastOnlineSource",""))){
            lastTrackPrefs.edit().putString("lastOnlineSource",pkg).commit();
        }
        officialBridge.setOnlineSource(isOnlinePlayer(pkg)?pkg:"");
    }
    private void rememberSource(int type,String pkg,boolean playing){
        if(type==DimMediaBridge.SOURCE_ONLINE&&isSelectableOnlinePlayer(pkg)){
            persistLastOnlineSource(pkg);
        }
        boolean identityChanged=type!=savedSourceType||!pkg.equals(savedSource);
        if(!identityChanged&&playing==sourcePrefs.getBoolean("playing",false))return;
        savedSourceType=type;
        savedSource=pkg;
        android.content.SharedPreferences.Editor editor=sourcePrefs.edit()
                .putInt("type",type).putString("package",pkg).putBoolean("playing",playing);
        if(identityChanged)editor.commit();
        else editor.apply();
    }
    private void rememberSession(MediaController selected){
        if(!started||selected==null||isNativeOemSource())return;
        String pkg=selected.getPackageName();
        boolean oemOnline=MediaSourcePolicy.isOemMultimediaPackage(pkg)
                &&(isOemOnlineSelected()||isOemOnlinePlayback(officialBridge.latestOemPlayback()));
        if(!MediaSourcePolicy.isBluetoothSource(pkg)&&!isOnlinePlayer(pkg)&&!oemOnline)return;
        PlaybackState state=selected.getPlaybackState();
        if(state==null)return;
        int playback=state.getState();
        if(playback!=PlaybackState.STATE_PLAYING&&playback!=PlaybackState.STATE_PAUSED
                &&playback!=PlaybackState.STATE_STOPPED)return;
        // Ignore passive session snapshots until the saved player or another live source starts.
        if(bootRestore&&bootWasPlaying&&!bootSourceWasActive&&playback!=PlaybackState.STATE_PLAYING)return;
        if(bootRestore&&playback==PlaybackState.STATE_PLAYING){
            bootSourceWasActive=true;
            bootResumeAllowed=false;
            bootPlaybackPending=false;
        }
        rememberSource(MediaSourcePolicy.isBluetoothSource(pkg)?DimMediaBridge.SOURCE_BLUETOOTH
                :DimMediaBridge.SOURCE_ONLINE,pkg,playback==PlaybackState.STATE_PLAYING);
    }
    private boolean isNativeOemSource(){
        return MediaSourcePolicy.isNativeCarOnlySource(clusterSourceLock)
                ||(bootRestore&&"auto".equals(preferred)
                        &&MediaSourcePolicy.isNativeCarOnlySource(bootSourceType));
    }
    /** Explicit user action. Prefers OEM TransitionActivity, with BT session and multimedia app fallbacks. */
    public boolean openNativeSource(String source){
        int type;
        String page;
        String radioTab=null;
        switch(source){
            case "bluetooth":
                type=DimMediaBridge.SOURCE_BLUETOOTH;
                page="bluetooth";
                break;
            case "usb":
                type=1;
                page="usb";
                break;
            case "radio":
                type=savedSourceType==4?4:3;
                page="localradio";
                radioTab=type==4?"tab_am":"tab_fm";
                break;
            default:
                return false;
        }
        Intent transition=resolveOemTransitionIntent(page,radioTab);
        if(transition!=null&&launchNativeSourceIntent(source,transition)){
            followNativeSource(type,type==DimMediaBridge.SOURCE_BLUETOOTH);
            return true;
        }
        MediaController btController=findBluetoothController();
        if(MediaSourcePolicy.canFallbackToBluetoothSession(
                source,btController!=null,officialBridge.isOemBluetoothActive())){
            if(btController!=null){
                selectBluetooth();
                if(controller!=null&&MediaSourcePolicy.isBluetoothSource(controller.getPackageName())
                        &&!isActivelyPlaying(controller.getPackageName(),controller.getPlaybackState())){
                    command("play");
                }
                return true;
            }
            followNativeSource(DimMediaBridge.SOURCE_BLUETOOTH,true);
            officialBridge.sendInternalControl("play",false,null);
            return true;
        }
        Intent fallback=resolveOemFallbackIntent(source,page,radioTab);
        if(fallback!=null&&launchNativeSourceIntent(source,fallback)){
            followNativeSource(type,type==DimMediaBridge.SOURCE_BLUETOOTH);
            return true;
        }
        UniLog.w(LogTags.MEDIA,"原车音源入口不可用","source",source);
        return false;
    }
    private Intent resolveOemTransitionIntent(String page,String radioTab){
        android.content.pm.PackageManager pm=context.getPackageManager();
        for(String pkg:new String[]{
                MediaSourcePolicy.WECARFLOW_PACKAGE,MediaSourcePolicy.ECARX_MULTIMEDIA_PACKAGE}){
            Intent intent=new Intent().setComponent(new ComponentName(pkg,pkg+".TransitionActivity"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    .putExtra("jumpView",page);
            if(radioTab!=null)intent.putExtra("target",radioTab);
            if(pm.resolveActivity(intent,0)!=null)return intent;
        }
        return null;
    }
    private Intent resolveOemFallbackIntent(String source,String page,String radioTab){
        android.content.pm.PackageManager pm=context.getPackageManager();
        for(String pkg:MediaSourcePolicy.nativeSourcePackages(source)){
            Intent launch=pm.getLaunchIntentForPackage(pkg);
            if(launch==null)continue;
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    .putExtra("jumpView",page);
            if(radioTab!=null)launch.putExtra("target",radioTab);
            return launch;
        }
        return null;
    }
    private boolean launchNativeSourceIntent(String source,Intent intent){
        try{
            context.startActivity(intent);
            return true;
        }catch(RuntimeException e){
            UniLog.w(LogTags.MEDIA,"原车音源入口不可用",e,"source",source);
            return false;
        }
    }
    private MediaController findBluetoothController(){
        MediaController first=null;
        for(MediaController candidate:observed){
            String pkg=candidate.getPackageName();
            if(!MediaSourcePolicy.isBluetoothSource(pkg))continue;
            if(isActivelyPlaying(pkg,candidate.getPlaybackState()))return candidate;
            if(first==null)first=candidate;
        }
        return first;
    }
    private String oemMultimediaPackage;
    private String defaultOemMultimediaPackage(){
        if(oemMultimediaPackage!=null)return oemMultimediaPackage;
        android.content.pm.PackageManager pm=context.getPackageManager();
        for(String pkg:new String[]{
                MediaSourcePolicy.WECARFLOW_PACKAGE,MediaSourcePolicy.ECARX_MULTIMEDIA_PACKAGE}){
            if(pm.getLaunchIntentForPackage(pkg)!=null){
                oemMultimediaPackage=pkg;
                return pkg;
            }
        }
        oemMultimediaPackage=MediaSourcePolicy.WECARFLOW_PACKAGE;
        return oemMultimediaPackage;
    }
    private boolean selectBluetooth(){
        if(!started)return false;
        cancelBootRestore();
        cancelPendingPlayback();
        abandonOemPreemptFocus();
        onlineAudioIntended=false;
        nativeBluetoothOwned=false;
        officialBridge.setNativeBluetoothOwned(false);
        clusterSourceLock=DimMediaBridge.SOURCE_BLUETOOTH;
        lastSelectBluetoothAt=SystemClock.elapsedRealtime();
        officialBridge.setOnlineLocked(false);
        for(MediaController candidate:observed){
            if(isOnlinePlayer(candidate.getPackageName()))pauseController(candidate);
        }
        MediaController bluetooth=findBluetoothController();
        PlaybackState state=bluetooth==null?null:bluetooth.getPlaybackState();
        if(state!=null||savedSourceType!=DimMediaBridge.SOURCE_BLUETOOTH){
            rememberSource(DimMediaBridge.SOURCE_BLUETOOTH,MediaSourcePolicy.BLUETOOTH_PACKAGE,
                    isActivelyPlaying(MediaSourcePolicy.BLUETOOTH_PACKAGE,state));
        }
        choose();
        changed.run();
        return controller!=null&&MediaSourcePolicy.isBluetoothSource(controller.getPackageName());
    }
    private void followNativeSource(int type,boolean explicitNativeBluetooth){
        boolean bluetooth=type==DimMediaBridge.SOURCE_BLUETOOTH;
        if(!started||(!bluetooth&&!MediaSourcePolicy.isNativeCarOnlySource(type)))return;
        cancelBootRestore();
        cancelPendingPlayback();
        abandonOemPreemptFocus();
        onlineAudioIntended=false;
        clusterSourceLock=type;
        if(bluetooth)lastSelectBluetoothAt=SystemClock.elapsedRealtime();
        nativeBluetoothOwned=bluetooth&&explicitNativeBluetooth;
        officialBridge.setOnlineLocked(false);
        officialBridge.setNativeBluetoothOwned(nativeBluetoothOwned);
        officialBridge.yieldToNativeSource();
        if(savedSourceType!=type){
            rememberSource(type,bluetooth?MediaSourcePolicy.BLUETOOTH_PACKAGE:"",false);
        }
        choose();
        if(MediaSourcePolicy.isUsbSource(type)){
            officialBridge.refreshOemPlayback(true);
            syncOemPoll();
        }
        changed.run();
    }
    private void select(List<MediaController> list){
        for(Map.Entry<MediaController,MediaController.Callback> entry:observedCallbacks.entrySet()){
            try{entry.getKey().unregisterCallback(entry.getValue());}catch(RuntimeException ignored){}
        }
        observedCallbacks.clear();
        observed.clear();
        activeSources=new JSONArray();
        boolean hasWecarflow=false;
        if(list!=null)for(MediaController c:list){
            String pkg=c.getPackageName();
            if(!context.getPackageName().equals(pkg)&&!MediaSourcePolicy.isCallSession(pkg)){
                observed.add(c);
                if(MediaSourcePolicy.WECARFLOW_PACKAGE.equals(pkg))hasWecarflow=true;
            }
        }
        if(started&&wecarflowController!=null&&!containsToken(observed,wecarflowController.getSessionToken())){
            observed.add(wecarflowController);
        }
        if(started&&wecarflowController==null&&(hasWecarflow||isOemOnlineSelected())){
            ensureWecarflowBrowserConnected();
        }
        preferControllable();
        UniLog.i(LogTags.MEDIA,"媒体会话列表已刷新","sessions",observed.size());
        choose();
        // Observe every session: a player's state can change without the
        // active-session list changing, including paused -> playing.
        for(MediaController c:observed){
            MediaController.Callback cb=createSessionCallback(c);
            observedCallbacks.put(c,cb);
            c.registerCallback(cb,handler);
        }
    }
    private static boolean containsToken(List<MediaController> list,android.media.session.MediaSession.Token token){
        if(token==null)return false;
        for(MediaController c:list)if(token.equals(c.getSessionToken()))return true;
        return false;
    }
    private boolean ensureWecarflowBrowserConnected(){
        if(!started)return false;
        if(wecarflowController!=null)return true;
        if(wecarflowBrowserConnecting)return true;
        try{
            Intent query=new Intent("android.media.browse.MediaBrowserService").setComponent(WECARFLOW_BROWSER_SERVICE);
            if(context.getPackageManager().resolveService(query,0)==null)return false;
            wecarflowBrowserConnecting=true;
            wecarflowBrowser=new MediaBrowser(context,WECARFLOW_BROWSER_SERVICE,new MediaBrowser.ConnectionCallback(){
                @Override public void onConnected(){
                    wecarflowBrowserConnecting=false;
                    if(!started||wecarflowBrowser==null||!wecarflowBrowser.isConnected())return;
                    try{
                        MediaController ctrl=new MediaController(context,wecarflowBrowser.getSessionToken());
                        wecarflowController=ctrl;
                        UniLog.i(LogTags.MEDIA,"已直连爱趣听 MediaBrowserService","package",ctrl.getPackageName());
                        if(!containsToken(observed,ctrl.getSessionToken())){
                            observed.add(ctrl);
                            preferControllable();
                            MediaController.Callback cb=createSessionCallback(ctrl);
                            observedCallbacks.put(ctrl,cb);
                            ctrl.registerCallback(cb,handler);
                        }
                        choose();
                        String pending=pendingWecarflowAction;
                        pendingWecarflowAction="";
                        if(!pending.isEmpty()){
                            dispatchWecarflowAction(ctrl,pending);
                        }
                        changed.run();
                    }catch(RuntimeException e){
                        UniLog.w(LogTags.MEDIA,"爱趣听 MediaController 绑定失败",e);
                    }
                }
                @Override public void onConnectionSuspended(){
                    wecarflowBrowserConnecting=false;
                    disconnectWecarflowBrowser();
                }
                @Override public void onConnectionFailed(){
                    wecarflowBrowserConnecting=false;
                    disconnectWecarflowBrowser();
                }
            },null);
            wecarflowBrowser.connect();
            return true;
        }catch(RuntimeException e){
            wecarflowBrowserConnecting=false;
            UniLog.w(LogTags.MEDIA,"连接爱趣听 MediaBrowserService 失败",e);
            return false;
        }
    }
    private void disconnectWecarflowBrowser(){
        wecarflowBrowserConnecting=false;
        pendingWecarflowAction="";
        wecarflowController=null;
        MediaBrowser b=wecarflowBrowser;
        wecarflowBrowser=null;
        if(b!=null){
            try{if(b.isConnected())b.disconnect();}catch(RuntimeException ignored){}
        }
        unbindWecarflowWidget();
    }
    private static int wecarflowWidgetCommandFor(String action){
        if("next".equals(action))return WECARFLOW_CMD_NEXT;
        if("previous".equals(action))return WECARFLOW_CMD_PREVIOUS;
        if("play".equals(action))return WECARFLOW_CMD_PLAY;
        if("pause".equals(action))return WECARFLOW_CMD_PAUSE;
        return -1;
    }
    private boolean sendWecarflowWidgetCommand(String action){
        int what=wecarflowWidgetCommandFor(action);
        if(what<0||!started)return false;
        Messenger messenger=wecarflowWidgetMessenger;
        if(messenger!=null){
            try{
                messenger.send(Message.obtain(null,what));
                UniLog.done(LogTags.MEDIA,"media/transport","action",action,"what",what,
                        "route","wecarflow-widget","source",MediaSourcePolicy.WECARFLOW_PACKAGE);
                return true;
            }catch(Exception e){
                UniLog.w(LogTags.MEDIA,"爱趣听 Widget 播控发送失败，重新绑定",e,"action",action);
                unbindWecarflowWidget();
            }
        }
        pendingWecarflowWidgetWhat=what;
        if(wecarflowWidgetBinding)return true;
        Intent intent=new Intent("com.tencent.wecarflow.service_init").setComponent(WECARFLOW_WIDGET_SERVICE);
        if(context.getPackageManager().resolveService(intent,0)==null){
            pendingWecarflowWidgetWhat=-1;
            return false;
        }
        ServiceConnection conn=new ServiceConnection(){
            @Override public void onServiceConnected(ComponentName name,IBinder service){
                wecarflowWidgetBinding=false;
                if(!started||wecarflowWidgetConnection!=this){
                    try{context.unbindService(this);}catch(RuntimeException ignored){}
                    return;
                }
                wecarflowWidgetMessenger=new Messenger(service);
                UniLog.i(LogTags.MEDIA,"已连接爱趣听 UpdateWidgetService");
                int queued=pendingWecarflowWidgetWhat;
                pendingWecarflowWidgetWhat=-1;
                if(queued>=0){
                    try{
                        wecarflowWidgetMessenger.send(Message.obtain(null,queued));
                        UniLog.done(LogTags.MEDIA,"media/transport","what",queued,
                                "route","wecarflow-widget","source",MediaSourcePolicy.WECARFLOW_PACKAGE);
                    }catch(Exception e){
                        UniLog.w(LogTags.MEDIA,"爱趣听 Widget 队列指令发送失败",e,"what",queued);
                    }
                }
            }
            @Override public void onServiceDisconnected(ComponentName name){
                wecarflowWidgetMessenger=null;
                wecarflowWidgetBinding=false;
            }
        };
        wecarflowWidgetConnection=conn;
        wecarflowWidgetBinding=true;
        try{
            if(context.bindService(intent,conn,Context.BIND_AUTO_CREATE))return true;
        }catch(RuntimeException e){
            UniLog.w(LogTags.MEDIA,"绑定爱趣听 UpdateWidgetService 失败",e);
        }
        wecarflowWidgetBinding=false;
        wecarflowWidgetConnection=null;
        pendingWecarflowWidgetWhat=-1;
        return false;
    }
    private void unbindWecarflowWidget(){
        wecarflowWidgetBinding=false;
        pendingWecarflowWidgetWhat=-1;
        wecarflowWidgetMessenger=null;
        ServiceConnection conn=wecarflowWidgetConnection;
        wecarflowWidgetConnection=null;
        if(conn!=null){
            try{context.unbindService(conn);}catch(RuntimeException ignored){}
        }
    }
    private boolean dispatchWecarflowAction(MediaController target,String action){
        if(target==null||action==null||action.isEmpty())return false;
        try{
            MediaController.TransportControls controls=target.getTransportControls();
            if("play".equals(action)){
                controls.play();
                UniLog.done(LogTags.MEDIA,"media/transport","action","play","route","wecarflow-browser","source",target.getPackageName());
                return true;
            }
            if("pause".equals(action)){
                controls.pause();
                UniLog.done(LogTags.MEDIA,"media/transport","action","pause","route","wecarflow-browser","source",target.getPackageName());
                return true;
            }
            if("next".equals(action)){
                controls.skipToNext();
                UniLog.done(LogTags.MEDIA,"media/transport","action","next","route","wecarflow-browser","source",target.getPackageName());
                return true;
            }
            if("previous".equals(action)){
                controls.skipToPrevious();
                UniLog.done(LogTags.MEDIA,"media/transport","action","previous","route","wecarflow-browser","source",target.getPackageName());
                return true;
            }
        }catch(RuntimeException e){
            UniLog.w(LogTags.MEDIA,"爱趣听直连播控失败",e,"action",action);
        }
        return false;
    }

    /**
     * 同一个播放器可能同时挂多个会话，而系统给的顺序不保证哪个能控制。
     *
     * <p>LX Music 就是现成的例子：`TrackPlayer` 声明了 PLAY / PAUSE / SKIP
     * （actions=311），旁边还挂着一个 `LXMusicMediaSession`（actions=0）的空壳。
     * 两个会话都是 STATE_PLAYING、都有元数据，{@link MediaSourcePolicy#selectSessions}
     * 在这两项上分不出差别，于是可能选中空壳 —— 底栏的上一首 / 暂停 / 下一首
     * 全变灰，可播放器本身完全可控。
     *
     * <p>只在**同一个包内部**把可控的会话往前挪一格，跨包的优先级（哪个应用
     * 在播就用哪个）一点不动。
     */
    private void preferControllable(){
        for(int i=0;i<observed.size();i++){
            MediaController first=observed.get(i);
            if(controllable(first))continue;
            for(int j=i+1;j<observed.size();j++){
                MediaController other=observed.get(j);
                if(other.getPackageName().equals(first.getPackageName())&&controllable(other)){
                    observed.set(j,first);observed.set(i,other);break;
                }
            }
        }
    }

    /** 会话是否声明了我们画在底栏上的任何一个传输动作；actions=0 的空壳返回 false。 */
    private static boolean controllable(MediaController c){
        PlaybackState p=c.getPlaybackState();
        long actions=p==null?0:p.getActions();
        return (actions&(PlaybackState.ACTION_PLAY|PlaybackState.ACTION_PAUSE|PlaybackState.ACTION_PLAY_PAUSE
                |PlaybackState.ACTION_SKIP_TO_NEXT|PlaybackState.ACTION_SKIP_TO_PREVIOUS))!=0;
    }
    private void choose(){
            UniLog.d(LogTags.MEDIA,"选择音源","observed",observed.size());
            activeSources=new JSONArray();
            String[] packages=new String[observed.size()];boolean[] playing=new boolean[observed.size()];
            boolean[] metadata=new boolean[observed.size()],current=new boolean[observed.size()];
            boolean onlineSessionExists=false,onlineActivelyPlaying=false,bluetoothActivelyPlaying=false;
            for(int i=0;i<observed.size();i++){
                MediaController c=observed.get(i);PlaybackState p=c.getPlaybackState();
                packages[i]=c.getPackageName();playing[i]=isActivelyPlaying(packages[i],p);
                MediaMetadata m=c.getMetadata();String title=sessionTitle(packages[i],m);
                metadata[i]=!title.isEmpty();
                current[i]=controller!=null&&controller.getSessionToken().equals(c.getSessionToken());
                boolean oemOnlineCandidate=MediaSourcePolicy.isOemMultimediaPackage(packages[i])
                        &&(isOemOnlineSelected()||(playing[i]&&!isNativeOemSource()&&!shouldSuppressOemMultimedia(currentOemSourceTypeForCheck())));
                if(isOnlinePlayer(packages[i])||oemOnlineCandidate){
                    onlineSessionExists=true;
                    if(playing[i])onlineActivelyPlaying=true;
                }else if(MediaSourcePolicy.isBluetoothSource(packages[i])&&playing[i]){
                    bluetoothActivelyPlaying=true;
                }
                try{activeSources.put(new JSONObject().put("package",packages[i]).put("playing",playing[i]));}catch(Exception ignored){}
            }
            boolean withinBluetoothGrace=(SystemClock.elapsedRealtime()-lastSelectBluetoothAt)<BLUETOOTH_SWITCH_GRACE_MS;
            if(MediaSourcePolicy.shouldReleaseBluetoothLock(
                    clusterSourceLock==DimMediaBridge.SOURCE_BLUETOOTH,
                    MediaSourcePolicy.isBluetoothSource(preferred),
                    onlineActivelyPlaying,bluetoothActivelyPlaying,withinBluetoothGrace)){
                clusterSourceLock=CLUSTER_SOURCE_AUTO;
                nativeBluetoothOwned=false;
                officialBridge.setNativeBluetoothOwned(false);
                UniLog.i(LogTags.MEDIA,"在线音乐已起播，解除蓝牙音源锁定","onlineActivelyPlaying",onlineActivelyPlaying);
            }
            boolean withinOnlineGrace=isWithinOnlineGrace();
            if(isOnlineLocked()&&hasPlayingCompetingOemSession()){
                pauseBluetoothControllers(shouldSuppressOemMultimedia(currentOemSourceTypeForCheck()));
            }
            if(MediaSourcePolicy.shouldReleaseOnlineLock(
                    clusterSourceLock==DimMediaBridge.SOURCE_ONLINE,
                    MediaSourcePolicy.isExplicitSelectableOnline(preferred,context.getPackageName()),
                    onlineSessionExists,onlineActivelyPlaying,bluetoothActivelyPlaying,withinOnlineGrace)){
                clusterSourceLock=CLUSTER_SOURCE_AUTO;
                officialBridge.setOnlineLocked(false);
                UniLog.i(LogTags.MEDIA,"自动解除在线音源锁定","onlineSessionExists",onlineSessionExists,"bluetoothPlaying",bluetoothActivelyPlaying);
            }
            if(clusterSourceLock==CLUSTER_SOURCE_AUTO&&"auto".equals(preferred)
                    &&!onlineActivelyPlaying&&!bluetoothActivelyPlaying){
                OfficialMediaBridge.OemPlayback oem=officialBridge.latestOemPlayback();
                if(oem!=null&&oem.available&&oem.playing
                        &&MediaSourcePolicy.isOemUsbPlayback(oem.sourceType,oem.packageName)){
                    clusterSourceLock=oem.sourceType==7?7:1;
                    officialBridge.yieldToNativeSource();
                }
            }
            boolean excludeBluetooth=isOnlineLocked();
            String effectivePreferred=preferred;
            String effectiveLast=lastSource;
            if(clusterSourceLock==DimMediaBridge.SOURCE_BLUETOOTH){
                effectivePreferred=MediaSourcePolicy.BLUETOOTH_PACKAGE;
            }else if(bootRestore&&"auto".equals(preferred)){
                String targetBoot=!bootOnlineSource.isEmpty()?bootOnlineSource:bootSource;
                if(bootSourceType==DimMediaBridge.SOURCE_BLUETOOTH)targetBoot=MediaSourcePolicy.BLUETOOTH_PACKAGE;
                if(!targetBoot.isEmpty()){
                    effectiveLast=targetBoot;
                    if(!onlineActivelyPlaying&&!bluetoothActivelyPlaying
                            &&(bootSourceType==DimMediaBridge.SOURCE_BLUETOOTH||!bootOnlineSource.isEmpty())){
                        effectivePreferred=targetBoot;
                    }
                }
            }
            int selected=!isNativeOemSource()?MediaSourcePolicy.selectSessions(
                    effectivePreferred,effectiveLast,packages,playing,metadata,current,excludeBluetooth):-1;
            MediaController next=selected>=0?observed.get(selected):null;
            MediaController switching=onlineSwitchController;
            if(switching!=null){
                MediaController live=null;
                for(MediaController candidate:observed)if(candidate.getSessionToken().equals(switching.getSessionToken())){live=candidate;break;}
                if(live==null){clearOnlineSwitch(true);}
                else{
                    next=live;
                    PlaybackState state=live.getPlaybackState();
                    if(state!=null&&state.getState()==PlaybackState.STATE_PLAYING)clearOnlineSwitch(true);
                }
            }
            if(!isOnlinePlayer(lastTrackPrefs.getString("lastOnlineSource", ""))){
                String only="";
                for(String pkg:packages)if(isOnlinePlayer(pkg)){
                    if(only.isEmpty())only=pkg;
                    else if(!only.equals(pkg)){only="";break;}
                }
                if(!only.isEmpty()){
                    persistLastOnlineSource(only);
                }
            }
            if(next!=null)lastSource=next.getPackageName();
            if(next!=null&&(isOnlinePlayer(next.getPackageName())
                    ||(MediaSourcePolicy.isOemMultimediaPackage(next.getPackageName())&&isOemOnlineSelected()))){
                persistLastOnlineSource(next.getPackageName());
            }
            noteSource(next==null?"":next.getPackageName(),observed.size());
            boolean controllerChanged=next==null?controller!=null:(controller==null||!next.getSessionToken().equals(controller.getSessionToken()));
            boolean sameOemShellPause=controllerChanged&&next!=null&&controller!=null
                    &&next.getPackageName().equals(controller.getPackageName())
                    &&MediaSourcePolicy.isOemMultimediaPackage(next.getPackageName())
                    &&next.getMetadata()==null&&next.getPlaybackState()==null;
            if(controllerChanged){
                if(!sameOemShellPause){lastCover=null;lastCoverKey="";coverData="";}
                artworkDirty=true;steeringMetaDirty=true;effects.clear();clearPlayFallback();
            }
            controller=next;
            if(controllerChanged)syncArtworkMetadata(next==null?null:next.getMetadata(),!sameOemShellPause);
            netease.setController(controller);
            actions.setController(controller);
            syncSteeringSession();
            syncOemPoll();
            if(controller!=null&&!pendingOnlineLaunchPackage.isEmpty()
                    &&pendingOnlineLaunchPackage.equals(controller.getPackageName())
                    &&withinOnlineGrace){
                pendingOnlineLaunchPackage="";
                claimPlayback(playbackGeneration);
                if(!isActivelyPlaying(controller.getPackageName(),controller.getPlaybackState())){
                    onlineSwitchController=controller;
                    onlineSwitchSource=controller.getPackageName();
                    onlineSwitchAttempts=0;
                    dispatchOnlinePlay(controller);
                    handler.removeCallbacks(onlineSwitchRetry);
                    handler.postDelayed(onlineSwitchRetry,ONLINE_SWITCH_RETRY_MS);
                }else{
                    bootPlaybackPending=false;
                }
            }
            maybeResumeBootSource();
            rememberSession(controller);
    }
    private void maybeResumeBootSource(){
        if(!started||!bootRestore||!bootResumeAllowed||!bootWasPlaying||bootSourceWasActive
                ||!authorized||isNativeOemSource())return;
        if(bootSourceType==DimMediaBridge.SOURCE_BLUETOOTH){
            maybeResumeBootBluetooth();
            return;
        }
        if(bootSourceType!=DimMediaBridge.SOURCE_ONLINE||!isOnlinePlayer(bootOnlineSource))return;
        MediaController target=controller!=null&&bootOnlineSource.equals(controller.getPackageName())?controller:null;
        if(target==null){
            for(MediaController candidate:observed){
                if(bootOnlineSource.equals(candidate.getPackageName())){target=candidate;break;}
            }
        }
        if(hasCompetingBootPlayback(target,true))return;
        if(target!=null){
            PlaybackState state=target.getPlaybackState();
            if(isActivelyPlaying(target.getPackageName(),state)){
                bootSourceWasActive=true;
                bootResumeAllowed=false;
                return;
            }
            int playback=state==null?PlaybackState.STATE_NONE:state.getState();
            long actions=state==null?0L:state.getActions();
            if(!MediaSourcePolicy.canResumeOnlinePlayerState(
                    playback,actions,NeteaseMediaAdapter.supports(target)))return;
            bootResumeAllowed=false;
            UniLog.i(LogTags.MEDIA,"开机自动恢复上次在线音乐播放","source",bootOnlineSource,"playback",playback);
            selectOnline(target,true);
            return;
        }
        if(!MediaSourcePolicy.shouldColdLaunchBootOnline(
                bootSourceType,DimMediaBridge.SOURCE_ONLINE,bootOnlineSource,
                context.getPackageName(),bootResumeAllowed,bootLaunchAttempted,false)){
            return;
        }
        bootLaunchAttempted=true;
        bootResumeAllowed=false;
        if(launchSource(bootOnlineSource)){
            UniLog.i(LogTags.MEDIA,"开机自动拉起上次在线音乐应用","source",bootOnlineSource);
            lockOnlineTargetPendingSession(bootOnlineSource,true);
        }else{
            UniLog.w(LogTags.MEDIA,"开机无法拉起上次在线音乐应用","source",bootOnlineSource);
        }
    }
    private void maybeResumeBootBluetooth(){
        MediaController target=findBluetoothController();
        PlaybackState state=target==null?null:target.getPlaybackState();
        if(state==null||!MediaSourcePolicy.canResumeBluetoothAtBoot(bootWasPlaying,state.getState(),
                state.getActions(),hasCompetingBootPlayback(target,false)))return;
        boolean sent=playBluetooth(target);
        if(sent){
            bootResumeAllowed=false;
            bootPlaybackPending=true;
            UniLog.i(LogTags.MEDIA,"已请求恢复上次蓝牙音乐播放");
        }
    }
    private boolean hasCompetingBootPlayback(MediaController target,boolean includeBluetooth){
        if(isConfirmedOemPlayback(officialBridge.latestOemPlayback(),includeBluetooth))return true;
        for(MediaController candidate:observed){
            if((target==null||!target.getSessionToken().equals(candidate.getSessionToken()))
                    &&!MediaSourcePolicy.OEM_MEDIACENTER_PACKAGE.equals(candidate.getPackageName())
                    &&isActivelyPlaying(candidate.getPackageName(),candidate.getPlaybackState()))return true;
        }
        return false;
    }
    /** Logs the selected session only when it changes: choose() also runs on
     *  every playback state change of the observed sessions. */
    private void noteSource(String source,int sessions){
        if(source.equals(loggedSource))return;
        String previous=loggedSource;
        loggedSource=source;
        if(source.isEmpty())UniLog.i(LogTags.MEDIA,"媒体会话已断开","previous",previous,"preferred",preferred,"lock",clusterSourceLock);
        else UniLog.i(LogTags.MEDIA,"媒体会话已连接","source",source,"previous",previous,"sessions",sessions,"preferred",preferred,"lock",clusterSourceLock);
    }
    /** Logs the metadata of the session that reported it. */
    private void noteMetadata(MediaMetadata m){
        String pkg=controller==null?"":controller.getPackageName();
        String title=sessionTitle(pkg,m);
        String artist=m==null?"":nullToEmpty(m.getString(MediaMetadata.METADATA_KEY_ARTIST));
        boolean artwork=artworkBitmap(m)!=null||!artworkUriString(m).isEmpty();
        UniLog.done(LogTags.MEDIA,"media/metadata","title",title,"artist",artist,"hasArtwork",artwork,
            "mediaId",m==null?"":nullToEmpty(m.getString(MediaMetadata.METADATA_KEY_MEDIA_ID)));
        // 有的播放器（汽水这类）会把歌词塞进 metadata 的私有键里。键名不可枚举就先打出来，
        // 命中 lyric/lrc 的连内容一起看，省得为每个播放器单独猜。
        if(m!=null){
            StringBuilder keys=new StringBuilder();
            for(String key:m.keySet()){
                if(keys.length()>0)keys.append(',');
                keys.append(key);
                String lower=key.toLowerCase(java.util.Locale.ROOT);
                if(lower.contains("lyric")||lower.contains("lrc")){
                    Object value=m.getText(key);
                    if(value==null)value=m.getString(key);
                    if(value!=null){
                        String text=String.valueOf(value);
                        UniLog.i(LogTags.MEDIA,"会话里带歌词","key",key,"chars",text.length(),
                            "head",text.substring(0,Math.min(60,text.length())).replace('\n','|'));
                    }
                }
            }
            UniLog.d(LogTags.MEDIA,"会话 metadata 键","keys",keys.toString(),"size",m.size());
        }
    }
    private static String nullToEmpty(String value){return value==null?"":value;}
    /** AVRCP 拿不到标签时蓝牙栈会把这些字面量填进 title / artist / album，
     *  它们不是曲目信息，是协议占位。当成空串交给 Dart 回落到「暂无播放 /
     *  等待媒体会话」，否则桌面会原样显示一串英文。 */
    private static final String[] METADATA_PLACEHOLDERS={
        "not provided","unavailable","unknown","unknown artist","unknown album","n/a"};
    private static String cleanMetadata(String value){
        if(value==null)return "";
        String text=value.trim();
        if(text.isEmpty())return "";
        String lower=text.toLowerCase(java.util.Locale.ROOT);
        for(String placeholder:METADATA_PLACEHOLDERS)
            if(placeholder.equals(lower))return "";
        return text;
    }
    /** 外部按键/回调要求的播放方向：状态已经对了就不发命令，免得把「播放」执行成「暂停」。 */
    private boolean setPlaying(boolean play){
        PlaybackState state=controller==null?null:controller.getPlaybackState();
        boolean playing=state!=null&&state.getState()==PlaybackState.STATE_PLAYING;
        if(play==playing)return false;
        return command("toggle-play");
    }
    /**
     * 方控、中控按键、原车媒体中心回调、系统媒体键路由的唯一入口。
     * 一次按键可能从两条通道先后到达（输入回调 + 媒体中心 onPlay），这里按动作分组
     * 折叠成一步，然后立刻刷新桌面媒体控制的状态。
     */
    public boolean onSteeringAction(String channel,String action){
        return onSteeringAction(channel,action,-1);
    }
    private boolean onSteeringAction(String channel,String action,int keyCode){
        // 方控到底从哪个通道来的、被识别成什么动作：区分「按键」和「滑动」只能靠这条。
        UniLog.d(LogTags.MEDIA,"方控动作","channel",channel,"action",action,"keyCode",keyCode);
        if(!steeringEnabled)return false;
        // 桌面这一轮没在观察会话（Flutter 侧一个监听都没有）：按键只计数不执行。
        // 原车本来就会把这颗键路由给播放器，我们再动一次就成了双重动作；
        // 而按键通道本身是常驻的，不跟着会话生命周期反注册，所以这里必须挡住。
        if(!started){idleDrops++;return false;}
        MediaController target=controller;
        long targetFlags=sessionFlags(target);
        boolean targetHandlesButtons=(targetFlags&MediaSession.FLAG_HANDLES_MEDIA_BUTTONS)!=0;
        boolean targetRequiresRelay=target!=null&&KugouKeyRelay.PACKAGE.equals(target.getPackageName());
        if(!SteeringKeyPolicy.shouldForwardMediaAction(
                channel,target!=null,targetHandlesButtons,targetRequiresRelay)){
            UniLog.skip(LogTags.MEDIA,"media/steering-input",
                    "reason","target-handles-media-buttons",
                    "action",action,"keyCode",keyCode,
                    "source",target==null?"":target.getPackageName(),
                    "flags",targetFlags);
            return false;
        }
        if(injectedEcho(action))return true;
        if(!steeringDedupe.accept(channel,action,SystemClock.elapsedRealtime()))return false;
        boolean accepted="play".equals(action)||"pause".equals(action)?setPlaying("play".equals(action)):command(action);
        changed.run();
        return accepted;
    }
    private static long sessionFlags(MediaController target){
        if(target==null)return 0L;
        try{
            return target.getFlags();
        }catch(RuntimeException unavailable){
            return 0L;
        }
    }
    /** 我们自己刚注入的键正在从别的通道回来：这一步已经做过了。 */
    private boolean injectedEcho(String action){
        String kind=SteeringKeyPolicy.kind(action);
        return !kind.isEmpty()&&kind.equals(lastInjectKind)&&SystemClock.elapsedRealtime()-lastInjectAt<INJECT_ECHO_MS;
    }
    private void markInjected(String action){
        lastInjectKind=SteeringKeyPolicy.kind(action);
        lastInjectAt=SystemClock.elapsedRealtime();
    }
    private boolean isOnlinePlayer(String source){
        return MediaSourcePolicy.isOnlineSource(source,context.getPackageName());
    }
    private boolean isSelectableOnlinePlayer(String source){
        return MediaSourcePolicy.isSelectableOnlineSource(source,context.getPackageName());
    }
    private static boolean isOemOnlinePlayback(OfficialMediaBridge.OemPlayback oem){
        return oem!=null&&oem.available&&oem.sourceType==DimMediaBridge.SOURCE_ONLINE
                &&MediaSourcePolicy.isOemMultimediaPackage(oem.packageName);
    }
    private static String sessionTitle(String pkg,MediaMetadata m){
        if(m==null)return "";
        return OemMediaMetadata.resolveTitle(
                pkg,
                cleanMetadata(m.getString(MediaMetadata.METADATA_KEY_TITLE)),
                cleanMetadata(m.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE)));
    }
    private MediaController findOnlineController(String requested){
        String[] candidates={
            MediaSourcePolicy.isExplicitOnline(preferred,context.getPackageName())?preferred:"",
            isOnlinePlayer(requested)?requested:"",
            lastTrackPrefs.getString("lastOnlineSource","")
        };
        for(String pkg:candidates){
            if(!isOnlinePlayer(pkg))continue;
            for(MediaController c:observed){
                if(pkg.equals(c.getPackageName()))return c;
            }
        }
        // 回退到当前已在播放或已有的任意在线音乐会话。
        for(MediaController c:observed){
            if(isOnlinePlayer(c.getPackageName())&&isActivelyPlaying(c.getPackageName(),c.getPlaybackState()))return c;
        }
        for(MediaController c:observed){
            if(isOnlinePlayer(c.getPackageName()))return c;
        }
        return null;
    }
    private MediaController findControllableController(String pkg){
        if(pkg==null||pkg.isEmpty())return null;
        for(MediaController c:observed){
            if(pkg.equals(c.getPackageName())&&controllable(c))return c;
        }
        if(MediaSourcePolicy.WECARFLOW_PACKAGE.equals(pkg)&&wecarflowController!=null){
            return wecarflowController;
        }
        return null;
    }
    private String resolvedOemOnlinePkg(){
        if(MediaSourcePolicy.isOemMultimediaPackage(preferred))return preferred;
        String last=lastTrackPrefs.getString("lastOnlineSource","");
        if(MediaSourcePolicy.isOemMultimediaPackage(last))return last;
        return defaultOemMultimediaPackage();
    }
    private boolean launchOemOnlineMusic(String pkg){
        String targetPkg=MediaSourcePolicy.isOemMultimediaPackage(pkg)?pkg:defaultOemMultimediaPackage();
        android.content.pm.PackageManager pm=context.getPackageManager();
        Intent transition=new Intent()
                .setComponent(new ComponentName(targetPkg,targetPkg+".TransitionActivity"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TOP)
                .putExtra("jumpView","aiquting");
        if(pm.resolveActivity(transition,0)!=null){
            try{
                context.startActivity(transition);
                UniLog.i(LogTags.MEDIA,"已拉起原车在线音乐（爱趣听）","package",targetPkg,"route","transition");
                return true;
            }catch(RuntimeException e){
                UniLog.w(LogTags.MEDIA,"TransitionActivity 拉起爱趣听失败",e,"package",targetPkg);
            }
        }
        Intent launch=pm.getLaunchIntentForPackage(targetPkg);
        if(launch!=null){
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    .putExtra("jumpView","aiquting");
            try{
                context.startActivity(launch);
                UniLog.i(LogTags.MEDIA,"已拉起原车多媒体应用","package",targetPkg,"route","launch");
                return true;
            }catch(RuntimeException e){
                UniLog.w(LogTags.MEDIA,"拉起原车多媒体应用失败",e,"package",targetPkg);
            }
        }
        return false;
    }
    private void pauseCompetingSourcesForOemOnline(){
        pauseBluetoothControllers(false);
        for(MediaController candidate:observed){
            if(isOnlinePlayer(candidate.getPackageName()))pauseController(candidate);
        }
    }
    private void scheduleOemOnlineConfirm(String pkg,int generation){
        handler.postDelayed(()->{
            if(!started||playbackGeneration!=generation||!isOemOnlineSelected()||!onlineAudioIntended)return;
            MediaController live=findControllableController(pkg);
            if(live!=null&&isActivelyPlaying(pkg,live.getPlaybackState()))return;
            OfficialMediaBridge.OemPlayback oem=officialBridge.latestOemPlayback();
            if(isOemOnlinePlayback(oem)&&oem.playing)return;
            UniLog.i(LogTags.MEDIA,"原车在线音乐未起播，回退拉起爱趣听界面","package",pkg);
            launchOemOnlineMusic(pkg);
        },1100);
    }
    private boolean selectOemOnline(String pkg,boolean triggerPlay){
        if(!started||!MediaSourcePolicy.isOemMultimediaPackage(pkg))return false;
        cancelBootRestore();
        cancelPendingPlayback();
        abandonOemPreemptFocus();
        pauseCompetingSourcesForOemOnline();
        nativeBluetoothOwned=false;
        officialBridge.setNativeBluetoothOwned(false);
        clusterSourceLock=DimMediaBridge.SOURCE_ONLINE;
        lastSelectOnlineAt=SystemClock.elapsedRealtime();
        onlineAudioIntended=triggerPlay;
        int generation=playbackGeneration;
        persistLastOnlineSource(pkg);
        officialBridge.setOnlineLocked(false);
        officialBridge.yieldToNativeSource();
        officialBridge.refreshOemPlayback(true);
        choose();
        syncOemPoll();
        if(!triggerPlay){
            changed.run();
            return true;
        }
        MediaController controllableTarget=findControllableController(pkg);
        if(controllableTarget!=null&&isActivelyPlaying(pkg,controllableTarget.getPlaybackState())){
            changed.run();
            return true;
        }
        if(MediaSourcePolicy.WECARFLOW_PACKAGE.equals(pkg)){
            ensureWecarflowBrowserConnected();
            if(sendWecarflowWidgetCommand("play")){
                scheduleOemOnlineConfirm(pkg,generation);
                changed.run();
                return true;
            }
        }
        if(controllableTarget!=null&&dispatchWecarflowAction(controllableTarget,"play")){
            scheduleOemOnlineConfirm(pkg,generation);
            changed.run();
            return true;
        }
        if(MediaSourcePolicy.WECARFLOW_PACKAGE.equals(pkg)&&ensureWecarflowBrowserConnected()){
            pendingWecarflowAction="play";
            scheduleOemOnlineConfirm(pkg,generation);
            changed.run();
            return true;
        }
        boolean launched=launchOemOnlineMusic(pkg);
        changed.run();
        return launched;
    }
    /** Quick switch targets a specific session, even when settings prefer another player. */
    public boolean switchToOnlineSource(String pkg){
        if(!started||!isSelectableOnlinePlayer(pkg))return false;
        if(MediaSourcePolicy.isOemMultimediaPackage(pkg)){
            preferred=pkg;
            return selectOemOnline(pkg,true);
        }
        for(MediaController candidate:observed){
            if(pkg.equals(candidate.getPackageName())){
                preferred=pkg;
                return selectOnline(candidate);
            }
        }
        return false;
    }
    /** The 在线音乐 tile: return to the online channel and resume the player
     * that was last heard, without asking which one. False leaves the caller
     * to show the picker (nothing heard yet and no player to launch). */
    public boolean resumeOnlineSource(){
        if(!started)return false;
        String last=lastTrackPrefs.getString("lastOnlineSource","");
        if(!isSelectableOnlinePlayer(last)&&savedSourceType==DimMediaBridge.SOURCE_ONLINE)last=savedSource;
        if(!isSelectableOnlinePlayer(last)&&isOnlinePlayer(bootOnlineSource))last=bootOnlineSource;
        if(!isSelectableOnlinePlayer(last)&&MediaSourcePolicy.isExplicitSelectableOnline(preferred,context.getPackageName()))last=preferred;
        if(MediaSourcePolicy.isOemMultimediaPackage(last)){
            return selectOemOnline(last,true);
        }
        if(isOnlinePlayer(last)){
            for(MediaController candidate:observed){
                if(last.equals(candidate.getPackageName()))return selectOnline(candidate);
            }
        }
        MediaController target=findOnlineController(last);
        if(target!=null)return selectOnline(target);
        // 上次的播放器还没有会话（进程被回收）：把它拉起来的同时锁定在线音源、
        // 暂停蓝牙并清掉旧蓝牙控制器，防止拉起期间桌面继续显示蓝牙音乐和旧曲目。
        if(!isOnlinePlayer(last)||!launchSource(last))return false;
        lockOnlineTargetPendingSession(last);
        return true;
    }
    /** Prepare pending online lock when cold-launching an online player from a native source. */
    public void prepareOnlineLaunch(String onlinePkg){
        if(!isSelectableOnlinePlayer(onlinePkg))return;
        preferred=onlinePkg;
        persistLastOnlineSource(onlinePkg);
        if(MediaSourcePolicy.isOemMultimediaPackage(onlinePkg)){
            if(started)selectOemOnline(onlinePkg,false);
            return;
        }
        if(started)lockOnlineTargetPendingSession(onlinePkg);
    }
    private void lockOnlineTargetPendingSession(String onlinePkg){
        lockOnlineTargetPendingSession(onlinePkg,false);
    }
    private void lockOnlineTargetPendingSession(String onlinePkg,boolean fromBoot){
        if(!fromBoot)cancelBootRestore();
        cancelPendingPlayback();
        onlineAudioIntended=true;
        boolean oemPaused=pauseCompetingSourcesForOnline();
        nativeBluetoothOwned=false;
        officialBridge.setNativeBluetoothOwned(false);
        clusterSourceLock=DimMediaBridge.SOURCE_ONLINE;
        lastSelectOnlineAt=SystemClock.elapsedRealtime();
        pendingOnlineLaunchPackage=isOnlinePlayer(onlinePkg)?onlinePkg:"";
        bootPlaybackPending=fromBoot;
        int generation=playbackGeneration;
        officialBridge.setOnlineLocked(true);
        if(isOnlinePlayer(onlinePkg))officialBridge.setOnlineSource(onlinePkg);
        if(controller!=null&&MediaSourcePolicy.isCompetingOemPackage(controller.getPackageName())){
            lastCover=null;lastCoverKey="";coverData="";artworkDirty=true;steeringMetaDirty=true;
            controller=null;netease.setController(null);actions.setController(null);
            syncArtworkMetadata(null,true);
        }
        syncSteeringSession();
        syncOemPoll();
        if(oemPaused){
            handler.postDelayed(()->{
                if(started&&playbackGeneration==generation&&isOnlineLocked())claimPlayback(generation);
            },OEM_PAUSE_SETTLE_MS);
        }else{
            claimPlayback(generation);
        }
        handler.postDelayed(()->{
            if(!started||generation!=playbackGeneration||pendingOnlineLaunchPackage.isEmpty())return;
            cancelPendingPlayback();
            choose();
            changed.run();
        },ONLINE_COLD_LAUNCH_GRACE_MS);
        changed.run();
    }
    private void pauseBluetoothControllers(boolean includeOemControllers){
        boolean oemBt=nativeBluetoothOwned||officialBridge.isOemBluetoothActive();
        for(MediaController candidate:observed){
            String pkg=candidate.getPackageName();
            if(MediaSourcePolicy.isBluetoothSource(pkg)
                    ||(includeOemControllers&&MediaSourcePolicy.isOemMultimediaPackage(pkg))){
                pauseController(candidate);
            }
        }
        if(!includeOemControllers&&oemBt)officialBridge.sendInternalControl("pause",false,null);
    }
    private boolean pauseCompetingSourcesForOnline(){
        OfficialMediaBridge.OemPlayback oem=officialBridge.latestOemPlayback();
        boolean oemPlaying=isConfirmedOemPlayback(oem,true);
        boolean competingSession=hasPlayingCompetingOemSession(true);
        boolean onlinePlaying=hasActivelyPlayingOnline();
        boolean pauseOem=MediaSourcePolicy.shouldPauseOemSourceOnOnlineSwitch(
                clusterSourceLock,nativeBluetoothOwned,officialBridge.isOemBluetoothActive(),
                oemPlaying);
        pauseBluetoothControllers(true);
        if(pauseOem)officialBridge.sendInternalControl("pause",true,null);
        if((oemPlaying||competingSession)&&!onlinePlaying){
            preemptOemAudioFocus();
            return true;
        }
        return pauseOem;
    }
    private void defendOnlineAgainstOemPlayback(){
        if(!onlineAudioIntended||!hasConfirmedCompetingPlayback())return;
        long now=SystemClock.elapsedRealtime();
        if(now-lastOemDefendAt<OEM_DEFEND_DEBOUNCE_MS)return;
        lastOemDefendAt=now;
        int generation=playbackGeneration;
        pauseBluetoothControllers(true);
        officialBridge.sendInternalControl("pause",true,null);
        boolean onlineStartingOrPlaying=hasOnlineActiveOrStarting();
        if(now-lastOnlinePlayDispatchAt>=ONLINE_PLAY_STARTUP_GUARD_MS
                &&now-lastUserPauseAt>=USER_PAUSE_GRACE_MS
                &&MediaSourcePolicy.shouldPreemptOemAudioFocus(
                        isOnlineLocked(),isNativeOemSource(),onlineStartingOrPlaying,true)){
            preemptOemAudioFocus();
        }
        handler.postDelayed(()->{
            if(!started||playbackGeneration!=generation||!isOnlineLocked()||!onlineAudioIntended)return;
            claimPlayback(generation);
            MediaController target=onlineSwitchController!=null?onlineSwitchController:controller;
            if(target!=null&&isOnlinePlayer(target.getPackageName())&&onlineAudioIntended
                    &&!hasOnlineActiveOrStarting()){
                dispatchOnlinePlay(target);
            }
        },OEM_PAUSE_SETTLE_MS);
    }
    private boolean selectOnline(String source){
        MediaController target=findOnlineController(source);
        return target!=null&&selectOnline(target);
    }
    private boolean selectOnline(MediaController target){
        return selectOnline(target,false);
    }
    private boolean selectOnline(MediaController target,boolean fromBoot){
        if(!fromBoot)cancelBootRestore();
        cancelPendingPlayback();
        boolean oemPaused=pauseCompetingSourcesForOnline();
        nativeBluetoothOwned=false;
        officialBridge.setNativeBluetoothOwned(false);
        clusterSourceLock=DimMediaBridge.SOURCE_ONLINE;
        lastSelectOnlineAt=SystemClock.elapsedRealtime();
        onlineAudioIntended=true;
        int generation=playbackGeneration;
        officialBridge.setOnlineLocked(true);
        // 仪表选了在线音乐：先暂停原车 USB/收音机与蓝牙播放，避免继续抢仪表与音频焦点。
        String resolved=target.getPackageName();
        if(!fromBoot){
            rememberSource(DimMediaBridge.SOURCE_ONLINE,resolved,
                    isActivelyPlaying(resolved,target.getPlaybackState()));
        }
        bootPlaybackPending=fromBoot;
        onlineSwitchController=target;onlineSwitchSource=resolved;onlineSwitchAttempts=0;
        lastCover=null;lastCoverKey="";coverData="";artworkDirty=true;steeringMetaDirty=true;
        controller=target;netease.setController(target);actions.setController(target);lastSource=resolved;
        persistLastOnlineSource(resolved);
        syncArtworkMetadata(target.getMetadata(),true);
        syncSteeringSession();syncOemPoll();
        handler.removeCallbacks(onlineSwitchRetry);
        if(oemPaused){
            // Give wecarflow's AudioFocusLoss / 50ms-delayed UsbControl.pause() time to clear
            // mPlayOnFocusGain before online AudioFocus & MediaCenter requestPlay fire.
            handler.postDelayed(()->{
                if(!started||playbackGeneration!=generation||onlineSwitchController!=target||!isOnlineLocked())return;
                claimPlayback(generation);
                dispatchOnlinePlay(target);
                handler.postDelayed(onlineSwitchRetry,ONLINE_SWITCH_RETRY_MS);
            },OEM_PAUSE_SETTLE_MS);
        }else{
            claimPlayback(generation);
            dispatchOnlinePlay(target);
            handler.postDelayed(onlineSwitchRetry,ONLINE_SWITCH_RETRY_MS);
        }
        changed.run();
        return true;
    }
    private void pauseController(MediaController target){
        try{
            target.getTransportControls().pause();
        }catch(RuntimeException ignored){}
    }
    private void dispatchOnlinePlay(MediaController target){
        abandonOemPreemptFocus();
        lastOnlinePlayDispatchAt=SystemClock.elapsedRealtime();
        try{
            if(NeteaseMediaAdapter.supports(target)){
                NeteaseMediaAdapter adapter=new NeteaseMediaAdapter(()->{});
                adapter.setController(target);adapter.command("play");adapter.stop();
            }else{
                PlaybackState state=target.getPlaybackState();
                if(state==null||(state.getActions()&(PlaybackState.ACTION_PLAY|PlaybackState.ACTION_PLAY_PAUSE))==0)return;
                target.getTransportControls().play();
            }
        }catch(RuntimeException ignored){}
    }
    private boolean hasActivelyPlayingOnline(){
        for(MediaController candidate:observed){
            String pkg=candidate.getPackageName();
            if(isOnlinePlayer(pkg)&&isActivelyPlaying(pkg,candidate.getPlaybackState()))return true;
        }
        return false;
    }
    private boolean hasOnlineActiveOrStarting(){
        for(MediaController candidate:observed){
            String pkg=candidate.getPackageName();
            if(!isOnlinePlayer(pkg))continue;
            PlaybackState state=candidate.getPlaybackState();
            if(isActivelyPlaying(pkg,state))return true;
            if(state!=null&&(state.getState()==PlaybackState.STATE_BUFFERING||state.getState()==8))return true;
        }
        return false;
    }
    private boolean hasPlayingCompetingOemSession(){
        return hasPlayingCompetingOemSession(isWithinOnlineGrace());
    }
    private boolean hasPlayingCompetingOemSession(boolean includeBluetooth){
        int oemType=currentOemSourceTypeForCheck();
        boolean suppressOem=shouldSuppressOemMultimedia(oemType);
        for(MediaController candidate:observed){
            String pkg=candidate.getPackageName();
            if(!MediaSourcePolicy.isCompetingOemPackage(pkg))continue;
            if(MediaSourcePolicy.isBluetoothSource(pkg)&&!includeBluetooth)continue;
            if(MediaSourcePolicy.isOemMultimediaPackage(pkg)&&!suppressOem)continue;
            PlaybackState state=candidate.getPlaybackState();
            if(state!=null&&state.getState()==PlaybackState.STATE_PLAYING)return true;
        }
        return false;
    }
    private boolean hasConfirmedCompetingPlayback(){
        // USAGE_MEDIA is also reported for the online player itself.
        return isConfirmedOemPlayback(officialBridge.latestOemPlayback(),isWithinOnlineGrace())
                ||hasPlayingCompetingOemSession();
    }
    private boolean isConfirmedOemPlayback(OfficialMediaBridge.OemPlayback oem,boolean includeBluetooth){
        if(oem==null)return false;
        if(MediaSourcePolicy.isOemMultimediaPackage(oem.packageName)&&!shouldSuppressOemMultimedia(oem.sourceType)){
            return false;
        }
        return MediaSourcePolicy.shouldDefendOnlineAgainstOemPlayback(
                true,includeBluetooth,oem.available,oem.playing,oem.sourceType,oem.packageName);
    }
    private void preemptOemAudioFocus(){
        if(audioManager==null||hasOnlineActiveOrStarting())return;
        handler.removeCallbacks(releasePreemptFocus);
        try{
            int granted;
            if(Build.VERSION.SDK_INT>=Build.VERSION_CODES.O){
                if(oemPreemptFocusRequest==null){
                    AudioAttributes attrs=new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build();
                    oemPreemptFocusRequest=new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                            .setAudioAttributes(attrs)
                            .setOnAudioFocusChangeListener(oemPreemptFocusListener,handler)
                            .build();
                }
                granted=audioManager.requestAudioFocus(oemPreemptFocusRequest);
            }else{
                granted=audioManager.requestAudioFocus(oemPreemptFocusListener,AudioManager.STREAM_MUSIC,AudioManager.AUDIOFOCUS_GAIN);
            }
            oemPreemptFocusHeld=granted==AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
            UniLog.i(LogTags.MEDIA,"抢占原车音频焦点以停止竞争音源","granted",oemPreemptFocusHeld);
        }catch(RuntimeException e){
            UniLog.w(LogTags.MEDIA,"抢占音频焦点失败",e);
        }
        handler.postDelayed(releasePreemptFocus,OEM_AUDIO_PREEMPT_HOLD_MS);
    }
    private void abandonOemPreemptFocus(){
        handler.removeCallbacks(releasePreemptFocus);
        if(audioManager==null||!oemPreemptFocusHeld)return;
        oemPreemptFocusHeld=false;
        try{
            if(Build.VERSION.SDK_INT>=Build.VERSION_CODES.O&&oemPreemptFocusRequest!=null){
                audioManager.abandonAudioFocusRequest(oemPreemptFocusRequest);
            }else{
                audioManager.abandonAudioFocus(oemPreemptFocusListener);
            }
        }catch(RuntimeException ignored){}
    }
    private void clearOnlineSwitch(boolean keepSelection){
        handler.removeCallbacks(onlineSwitchRetry);
        if(onlineSwitchController!=null)bootPlaybackPending=false;
        onlineSwitchController=null;onlineSwitchSource="";onlineSwitchAttempts=0;
        if(!keepSelection)choose();
    }
    private void cancelPendingPlayback(){
        playbackGeneration++;
        pendingOnlineLaunchPackage="";
        bootPlaybackPending=false;
        clearOnlineSwitch(true);
        clearPlayFallback();
        abandonOemPreemptFocus();
    }
    private void claimPlayback(int generation){
        officialBridge.claimCurrent(()->playbackGeneration==generation);
    }
    /** Mirror the selected source into a standard active MediaSession. The
     * steering-wheel dispatcher can now target transport callbacks and the
     * instrument cluster can consume the same title/artist/playback state. */
    /** 当前曲目的歌词文本，供原车 getLyric/getLyricContent 使用。 */
    private volatile String clusterLyric="";
    /** 缓存封面属于哪一首：标题|歌手|mediaId，换了歌就不再复用。 */
    private String lastCoverKey="";
    /** 上一次 metadata 的曲目键 / 封面指纹，用来判断该不该让原车重新取图。 */
    private static final String METADATA_KEY_DISPLAY_ICON="android.media.metadata.DISPLAY_ICON";
    private static final String METADATA_KEY_DISPLAY_ICON_URI="android.media.metadata.DISPLAY_ICON_URI";
    private String metaKey="";
    private long metaArtSig;
    private String uriArtKey="";
    private Bitmap uriArtBitmap;
    private String uriArtLoading="";
    private static Bitmap artworkBitmap(MediaMetadata m){
        if(m==null)return null;
        Bitmap b=m.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART);
        if(b==null)b=m.getBitmap(MediaMetadata.METADATA_KEY_ART);
        if(b==null)b=m.getBitmap(METADATA_KEY_DISPLAY_ICON);
        return b!=null&&!b.isRecycled()?b:null;
    }
    private static String artworkUriString(MediaMetadata m){
        if(m==null)return "";
        String uri=cleanMetadata(m.getString(MediaMetadata.METADATA_KEY_ALBUM_ART_URI));
        if(uri.isEmpty())uri=cleanMetadata(m.getString(MediaMetadata.METADATA_KEY_ART_URI));
        if(uri.isEmpty())uri=cleanMetadata(m.getString(METADATA_KEY_DISPLAY_ICON_URI));
        if(uri.isEmpty()&&m.getDescription()!=null&&m.getDescription().getIconUri()!=null){
            uri=cleanMetadata(m.getDescription().getIconUri().toString());
        }
        return uri;
    }
    private Bitmap cachedUriArtwork(String pkg,MediaMetadata m){
        String uri=artworkUriString(m);
        if(uri.isEmpty())return null;
        String key=coverKey(pkg,m)+"\u0000"+uri;
        if(key.equals(uriArtKey)&&uriArtBitmap!=null&&!uriArtBitmap.isRecycled())return uriArtBitmap;
        ensureUriArtwork(pkg,m,uri,key);
        return null;
    }
    private Bitmap resolvedArtwork(String pkg,MediaMetadata m){
        Bitmap bitmap=artworkBitmap(m);
        if(bitmap!=null)return bitmap;
        return cachedUriArtwork(pkg,m);
    }
    private void ensureUriArtwork(String pkg,MediaMetadata m,String uri,String key){
        if(uri.isEmpty()||key.equals(uriArtLoading)||key.equals(uriArtKey))return;
        uriArtLoading=key;
        final String wantKey=key;
        final String wantUri=uri;
        new Thread(()->{
            Bitmap decoded=decodeArtworkUri(wantUri);
            handler.post(()->{
                if(!wantKey.equals(uriArtLoading))return;
                uriArtLoading="";
                if(decoded==null||decoded.isRecycled())return;
                uriArtKey=wantKey;
                uriArtBitmap=decoded;
                artworkDirty=true;
                lastCover=null;
                lastCoverKey="";
                coverData="";
                if(controller!=null)syncArtworkMetadata(controller.getMetadata(),true);
                changed.run();
            });
        },"uni-art-uri").start();
    }
    private Bitmap decodeArtworkUri(String raw){
        if(raw==null||raw.isEmpty())return null;
        try{
            Uri uri=Uri.parse(raw);
            String scheme=uri.getScheme()==null?"":uri.getScheme().toLowerCase(java.util.Locale.ROOT);
            if("http".equals(scheme)||"https".equals(scheme)){
                HttpURLConnection conn=(HttpURLConnection)new URL(raw).openConnection();
                conn.setConnectTimeout(2500);
                conn.setReadTimeout(2500);
                conn.setInstanceFollowRedirects(true);
                try(InputStream in=conn.getInputStream()){
                    return BitmapFactory.decodeStream(in);
                }finally{conn.disconnect();}
            }
            try(InputStream in=context.getContentResolver().openInputStream(uri)){
                if(in!=null)return BitmapFactory.decodeStream(in);
            }
        }catch(Exception|OutOfMemoryError ignored){}
        return null;
    }
    private static long artworkSignature(Bitmap bitmap){
        if(bitmap==null||bitmap.isRecycled())return 0L;
        long sig=1469598103934665603L;
        sig=(sig^bitmap.getWidth())*1099511628211L;
        sig=(sig^bitmap.getHeight())*1099511628211L;
        try{
            Bitmap tiny=Bitmap.createScaledBitmap(bitmap,16,16,false);
            ByteArrayOutputStream bytes=new ByteArrayOutputStream(256);
            tiny.compress(Bitmap.CompressFormat.JPEG,30,bytes);
            if(tiny!=bitmap)tiny.recycle();
            for(byte b:bytes.toByteArray())sig=(sig^(b&0xff))*1099511628211L;
        }catch(RuntimeException|OutOfMemoryError ignored){}
        return sig==0L?1L:sig;
    }
    private void syncArtworkMetadata(MediaMetadata m,boolean forceInvalidate){
        String pkg=controller==null?"":controller.getPackageName();
        String key=coverKey(pkg,m);
        Bitmap bitmap=resolvedArtwork(pkg,m);
        if(bitmap!=null){
            lastCover=bitmap;lastCoverKey=key;
        }else if(!key.equals(lastCoverKey)){
            lastCover=null;lastCoverKey="";
        }
        boolean hasCached=!key.isEmpty()&&lastCover!=null&&!lastCover.isRecycled()&&key.equals(lastCoverKey);
        long sig=bitmap!=null?artworkSignature(bitmap):(hasCached?metaArtSig:0L);
        if(forceInvalidate||!key.equals(metaKey)||sig!=metaArtSig){
            metaKey=key;metaArtSig=sig;OfficialMediaBridge.invalidateArtwork();
        }
    }
    private static String coverKey(String pkg,MediaMetadata m){
        if(m==null)return "";
        String title=sessionTitle(pkg,m);
        CharSequence artist=m.getText(MediaMetadata.METADATA_KEY_ARTIST);
        String id=m.getString(MediaMetadata.METADATA_KEY_MEDIA_ID);
        return title+"\u0000"+(artist==null?"":artist)+"\u0000"+(id==null?"":id);
    }
    private void syncSteeringSession(){
        // 原车 IMusicPlaybackInfo.getArtwork() 要 URI：把当前封面（没有就用占位图）
        // 交给桥去落盘授权，原车来问的时候才拿得到图。
        OfficialMediaBridge.artworkSource(()->{
            MediaController current=controller;
            MediaMetadata meta=current==null?null:current.getMetadata();
            if(meta==null)return stubCover();
            String key=coverKey(current.getPackageName(),meta);
            Bitmap fromMeta=resolvedArtwork(current.getPackageName(),meta);
            if(fromMeta!=null)return fromMeta;
            // 缓存的那张只在「还属于当前这首」时才用，否则仪表会出现上一首的图。
            if(lastCover!=null&&!lastCover.isRecycled()&&key.equals(lastCoverKey))return lastCover;
            return stubCover();
        },()->{
            MediaController current=controller;
            return current==null?"":coverKey(current.getPackageName(),current.getMetadata());
        });
        OfficialMediaBridge.lyricSource(()->clusterLyric);
        // The platform's A2DP sink owns the Bluetooth transport. Mirroring it
        // creates a competing media-button session and can steal wheel keys
        // after the phone reconnects. Respect an actively playing Bluetooth
        // session even when the UI is pinned to a paused online player.
        boolean onlineLocked=isOnlineLocked();
        officialBridge.setOnlineLocked(shouldBridgeLockOnline());
        officialBridge.setNativeBluetoothOwned(nativeBluetoothOwned);
        if(isNativeOemSource()||nativeBluetoothOwned){
            officialBridge.yieldToNativeSource();
            steeringSession.setActive(false);
            noteSteering(false);
            return;
        }
        boolean bluetoothSelected=controller!=null&&MediaSourcePolicy.isBluetoothSource(controller.getPackageName());
        boolean bluetoothPlaying=false;
        for(MediaController candidate:observed){
            if(!MediaSourcePolicy.isBluetoothSource(candidate.getPackageName()))continue;
            PlaybackState state=candidate.getPlaybackState();
            if(state!=null&&state.getState()==PlaybackState.STATE_PLAYING){bluetoothPlaying=true;break;}
        }
        PlaybackState selectedState=controller==null?null:controller.getPlaybackState();
        if(bluetoothSelected){
            if(!onlineLocked)officialBridge.update(controller);
            steeringSession.setActive(false);
            noteSteering(false);
            return;
        }
        boolean onlineSwitchActive=onlineSwitchController!=null;
        boolean selectedActive=controller!=null&&isActivelyPlaying(controller.getPackageName(),selectedState);
        if(!onlineLocked&&!onlineSwitchActive&&bluetoothPlaying&&!selectedActive){
            updateOfficialFallback();
            steeringSession.setActive(false);
            return;
        }
        if(controller==null){updateOfficialFallback();steeringSession.setActive(false);noteSteering(false);return;}
        officialBridge.update(controller);
        try{
            if(steeringMetaDirty){
                steeringMetaDirty=false;
                MediaMetadata source=controller.getMetadata();
                MediaMetadata.Builder metadata=new MediaMetadata.Builder();
                if(source!=null){
                    String resolvedTitle=sessionTitle(controller.getPackageName(),source);
                    if(!resolvedTitle.isEmpty())metadata.putText(MediaMetadata.METADATA_KEY_TITLE,resolvedTitle);
                    copyText(source,metadata,MediaMetadata.METADATA_KEY_ARTIST);
                    copyText(source,metadata,MediaMetadata.METADATA_KEY_ALBUM);
                    copyText(source,metadata,MediaMetadata.METADATA_KEY_DISPLAY_TITLE);
                    copyText(source,metadata,MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE);
                    copyText(source,metadata,MediaMetadata.METADATA_KEY_MEDIA_ID);
                    long duration=source.getLong(MediaMetadata.METADATA_KEY_DURATION);if(duration>0)metadata.putLong(MediaMetadata.METADATA_KEY_DURATION,duration);
                    Bitmap art=resolvedArtwork(controller.getPackageName(),source);
                    boolean fromPlayer=art!=null;
                    // 缓存的那张只在还属于当前这首时才用，避免会话里挂着上一首的图。
                    if(!fromPlayer&&lastCover!=null&&!lastCover.isRecycled()&&coverKey(controller.getPackageName(),source).equals(lastCoverKey)){art=lastCover;fromPlayer=true;}
                    // 会话里不塞占位图：实测仪表不读这条会话，占位图只会污染系统媒体面板。
                    if(art!=null&&!art.isRecycled())metadata.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART,art);
                    if(coverTrace!=fromPlayer){coverTrace=fromPlayer;
                        UniLog.i(LogTags.MEDIA,"方向盘媒体会话封面","fromPlayer",fromPlayer,"has",art!=null);}
                    if(PROBE_MARKER){
                        CharSequence probeTitle=source.getText(MediaMetadata.METADATA_KEY_TITLE);
                        if(probeTitle!=null)metadata.putText(MediaMetadata.METADATA_KEY_TITLE,probeTitle+"·UNI");
                        CharSequence probeDisplay=source.getText(MediaMetadata.METADATA_KEY_DISPLAY_TITLE);
                        metadata.putText(MediaMetadata.METADATA_KEY_DISPLAY_TITLE,(probeDisplay!=null?probeDisplay:probeTitle)+"·UNI");
                    }
                }
                steeringSession.setMetadata(metadata.build());
                Intent launch=context.getPackageManager().getLaunchIntentForPackage(controller.getPackageName());
                if(launch!=null)steeringSession.setSessionActivity(android.app.PendingIntent.getActivity(context,0,launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),android.app.PendingIntent.FLAG_UPDATE_CURRENT));
            }
            PlaybackState p=controller.getPlaybackState();
            long actions=PlaybackState.ACTION_PLAY|PlaybackState.ACTION_PAUSE|PlaybackState.ACTION_PLAY_PAUSE;
            if(p!=null)actions|=p.getActions()&(PlaybackState.ACTION_SKIP_TO_NEXT|PlaybackState.ACTION_SKIP_TO_PREVIOUS|PlaybackState.ACTION_SEEK_TO);
            if(NeteaseMediaAdapter.supports(controller))actions|=PlaybackState.ACTION_SKIP_TO_NEXT|PlaybackState.ACTION_SKIP_TO_PREVIOUS|PlaybackState.ACTION_SEEK_TO;
            steeringSession.setPlaybackState(new PlaybackState.Builder().setActions(actions)
                .setState(p==null?PlaybackState.STATE_NONE:p.getState(),p==null?0:Math.max(0,p.getPosition()),p==null?0:p.getPlaybackSpeed(),SystemClock.elapsedRealtime()).build());
            // 仪表那条链路只吃「播放状态 + 时长」，文案封面走原车媒体中心；开关关着时一次都不写。
            // 状态/时长没变时 DimMediaBridge 自己会跳过，所以这里跟着状态回调走不会刷屏。
            MediaMetadata clusterMeta=controller.getMetadata();
            if(dimClusterEnabled)dim.push(p!=null&&p.getState()==PlaybackState.STATE_PLAYING,
                clusterMeta==null?-1:clusterMeta.getLong(MediaMetadata.METADATA_KEY_DURATION),0,
                sessionTitle(controller.getPackageName(),clusterMeta),
                clusterMeta==null?"":clusterMeta.getString(MediaMetadata.METADATA_KEY_ARTIST),
                clusterMeta==null?"":clusterMeta.getString(MediaMetadata.METADATA_KEY_ALBUM),
                clusterMeta==null?"":clusterMeta.getString(MediaMetadata.METADATA_KEY_MEDIA_ID));
            steeringSession.setActive(true);
            noteSteering(true);
        }catch(Exception|LinkageError e){UniLog.w(LogTags.MEDIA,"Unable to synchronize steering media session",e,"tag","UniMedia");steeringSession.setActive(false);noteSteering(false);}
    }
    /** Publish a paused cached/Bluetooth source to OEM MediaCenter when cold-boot sessions haven't spun up yet. */
    private void updateOfficialFallback(){
        if(isOemOnlineSelected()){
            officialBridge.yieldToNativeSource();
            return;
        }
        String savedSrc=lastTrackPrefs.getString("source","");
        String savedTitle=lastTrackPrefs.getString("title","");
        String savedArtist=lastTrackPrefs.getString("artist","");
        String savedAlbum=lastTrackPrefs.getString("album","");
        long savedDuration=lastTrackPrefs.getLong("duration",0);
        boolean onlineLocked=isOnlineLocked();
        if(onlineLocked){
            String onlinePkg=MediaSourcePolicy.isExplicitOnline(preferred,context.getPackageName())
                ?preferred:lastTrackPrefs.getString("lastOnlineSource","");
            if(onlinePkg.isEmpty())onlinePkg=savedSrc;
            if(!isOnlinePlayer(onlinePkg))return;
            boolean same=onlinePkg.equals(savedSrc)&&!savedTitle.isEmpty();
            officialBridge.updateCachedFallback(onlinePkg,same?savedTitle:"",same?savedArtist:"",same?savedAlbum:"",same?savedDuration:0);
            return;
        }
        if(clusterSourceLock==DimMediaBridge.SOURCE_BLUETOOTH){
            boolean sameBt=MediaSourcePolicy.isBluetoothSource(savedSrc)&&!savedTitle.isEmpty();
            officialBridge.updateCachedFallback(MediaSourcePolicy.BLUETOOTH_PACKAGE,
                sameBt?savedTitle:"蓝牙音乐",sameBt?savedArtist:"",sameBt?savedAlbum:"",sameBt?savedDuration:0);
            return;
        }
        if(!savedSrc.isEmpty()&&!savedTitle.isEmpty()){
            officialBridge.updateCachedFallback(savedSrc,savedTitle,savedArtist,savedAlbum,savedDuration);
            return;
        }
        officialBridge.updateCachedFallback(MediaSourcePolicy.BLUETOOTH_PACKAGE,"蓝牙音乐","","",0);
    }
    /** Logs the mirrored steering session only when its state flips. */
    private void noteSteering(boolean active){
        if(steeringActive==active)return;
        steeringActive=active;
        UniLog.i(LogTags.MEDIA,active?"方向盘媒体会话已发布":"方向盘媒体会话已撤下","active",active);
    }
    private static void copyText(MediaMetadata source,MediaMetadata.Builder target,String key){
        CharSequence value=source.getText(key);if(value!=null&&value.length()>0)target.putText(key,value);
    }
    private String anchorTrackKey="";
    private boolean anchorPlaying,anchorPositionKnown;
    private float anchorSpeed;
    private long anchorPositionMs=-1,anchorSampledAtMs=-1;

    /** 传输控制落地率：确认落地 / 超时没动 / 直接改注入 各多少次。 */
    private JSONObject effectSnapshot(){
        JSONObject out=new JSONObject();
        try{
            out.put("confirmed",effects.confirmed()).put("missed",effects.missed())
                .put("escalated",effects.escalated()).put("pending",effects.armed())
                .put("action",effects.action());
        }catch(Exception ignored){}
        return out;
    }
    public JSONObject snapshot(){
        JSONObject j=new JSONObject();try{
            JSONObject official=officialBridge.snapshot();
            j.put("authorized",authorized).put("available",controller!=null).put("playing",false).put("preferredPackage",preferred).put("sessions",activeSources)
                .put("carSourceType",MediaSourcePolicy.uiCarSourceType(
                    clusterSourceLock,
                    officialBridge.latestOemPlayback()!=null&&officialBridge.latestOemPlayback().available,
                    officialBridge.latestOemPlayback()==null?-1:officialBridge.latestOemPlayback().sourceType,
                    officialBridge.latestOemPlayback()==null?"":officialBridge.latestOemPlayback().packageName,
                    officialBridge.latestOemPlayback()==null?"":officialBridge.latestOemPlayback().mediaPath,
                    controller==null?"":controller.getPackageName()))
                .put("steeringControlReady",official.optBoolean("registered"))
                .put("steeringEnabled",steeringEnabled)
                .put("instrumentEnabled",instrumentEnabled)
                .put("steeringKeys",steeringKeys.snapshot())
                .put("steeringIdleDrops",idleDrops)
                .put("dimClusterEnabled",dimClusterEnabled)
                .put("dimCluster",dim.snapshot())
                .put("transportEffect",effectSnapshot())
                .put("steeringInject",injector.snapshot().put("kugou",kugou.snapshot()))
                .put("instrumentMetadataReady",official.optBoolean("playbackAccepted"))
                .put("officialMedia",official)
                .put("reason",!authorized?"请授权媒体访问":controller==null?"所选播放器尚未建立媒体会话":"");
            if(controller!=null){
                String pkg=controller.getPackageName();
                MediaMetadata m=controller.getMetadata();PlaybackState p=controller.getPlaybackState();
                boolean isOemPkg=MediaSourcePolicy.isOemMultimediaPackage(pkg);
                boolean oemOnlineShell=isOemPkg&&p==null;
                OfficialMediaBridge.OemPlayback oem=isOemPkg?officialBridge.latestOemPlayback():null;
                if(isOemPkg){
                    j.put("carSourceType",MediaSourcePolicy.uiCarSourceType(
                        clusterSourceLock,
                        oem!=null&&oem.available,
                        oem==null?-1:oem.sourceType,
                        oem==null?"":oem.packageName,
                        oem==null?"":oem.mediaPath,
                        pkg));
                }
                String rawTitle=cleanMetadata(m==null?null:m.getString(MediaMetadata.METADATA_KEY_TITLE));
                String displayTitle=cleanMetadata(m==null?null:m.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE));
                String title=OemMediaMetadata.resolveTitle(pkg,rawTitle,displayTitle);
                String inlineLyric=OemMediaMetadata.resolveInlineLyric(pkg,rawTitle,displayTitle);
                String artist=cleanMetadata(m==null?null:m.getString(MediaMetadata.METADATA_KEY_ARTIST));
                long duration=m==null?0:Math.max(0,m.getLong(MediaMetadata.METADATA_KEY_DURATION));
                boolean missingTitle=title==null||title.trim().isEmpty();
                MediaTextRetention.Track track=retainedTrack.update(controller.getSessionToken(),
                    (p!=null&&p.getState()==PlaybackState.STATE_PAUSED)||oemOnlineShell,
                    new MediaTextRetention.Track(title,artist,cleanMetadata(m==null?null:m.getString(MediaMetadata.METADATA_KEY_ALBUM)),duration));
                boolean restored=false;
                if(!track.known()&&missingTitle&&oemOnlineShell&&isOemOnlinePlayback(oem)){
                    String oemTitle=cleanMetadata(oem.title);
                    if(!oemTitle.isEmpty()){
                        track=new MediaTextRetention.Track(oemTitle,cleanMetadata(oem.artist),
                                cleanMetadata(oem.album),Math.max(0L,oem.durationMs));
                        restored=true;
                    }
                }
                if(!track.known()&&missingTitle
                        &&((p!=null&&p.getState()==PlaybackState.STATE_PAUSED)||oemOnlineShell)
                        &&pkg.equals(lastTrackPrefs.getString("source", ""))){
                    MediaTextRetention.Track saved=new MediaTextRetention.Track(lastTrackPrefs.getString("title", ""),
                        lastTrackPrefs.getString("artist", ""),lastTrackPrefs.getString("album", ""),lastTrackPrefs.getLong("duration",0));
                    if(saved.known()){track=saved;restored=true;}
                }
                title=track.title;artist=track.artist;duration=track.durationMs;
                if(track.known()&&!missingTitle)saveTrack(pkg,track,position(p));
                j.put("source",pkg).put("sourceLabel",sourceLabel(pkg)).put("title",title).put("artist",artist)
                    .put("collection",track.album)
                    .put("cached",restored)
                    .put("playing",p!=null&&p.getState()==PlaybackState.STATE_PLAYING);
                long actions=p==null?0:p.getActions();
                boolean canNext=((actions&PlaybackState.ACTION_SKIP_TO_NEXT)!=0)||oemOnlineShell;
                boolean canPrevious=((actions&PlaybackState.ACTION_SKIP_TO_PREVIOUS)!=0)||oemOnlineShell;
                boolean canToggle=(p!=null&&(actions&(p.getState()==PlaybackState.STATE_PLAYING?(PlaybackState.ACTION_PAUSE|PlaybackState.ACTION_PLAY_PAUSE):(PlaybackState.ACTION_PLAY|PlaybackState.ACTION_PLAY_PAUSE)))!=0)
                        ||oemOnlineShell;
                String art=missingTitle&&track.known()&&!coverData.isEmpty()?coverData:artwork(pkg,m);
                if(art.isEmpty()&&isOemPkg&&oem!=null&&oem.available&&!oem.artworkBase64.isEmpty()
                        &&(OemMediaMetadata.sameTrack(title,artist,cleanMetadata(oem.title),cleanMetadata(oem.artist))
                            ||cleanMetadata(oem.title).isEmpty()
                            ||MediaSourcePolicy.isOemMultimediaPackage(oem.packageName))){
                    art=oem.artworkBase64;
                }
                j.put("canNext",canNext)
                    .put("canSeek",(actions&PlaybackState.ACTION_SEEK_TO)!=0)
                    .put("canPrevious",canPrevious)
                    .put("canToggle",canToggle)
                    .put("artwork",art);
                // Android has no universal lyrics contract. Take an explicit text payload
                // when the source publishes one; otherwise identify the recording from the
                // session metadata. An unmatched track stays empty, it is never guessed.
                String text;
                String source;
                if(NeteaseMediaAdapter.supports(controller)){
                    text=netease.getLyrics();
                    source=netease.getLyricsSource();
                }else{
                    text=readLyrics(m,controller.getExtras());
                    source=text.isEmpty()?"":"media-session";
                }
                if(text.isEmpty()){
                    // A local audio file carries its own lyrics; that beats every catalogue.
                    text=localLyrics(m,controller.getExtras());
                    if(!text.isEmpty())source="embedded";
                }
                if(text.isEmpty()&&isOemPkg&&oem!=null&&oem.available&&!oem.lyricText.isEmpty()
                        &&OemMediaMetadata.sameTrack(title,artist,cleanMetadata(oem.title),cleanMetadata(oem.artist))){
                    text=oem.lyricText;
                    source=oem.lyricSource.isEmpty()?"oem-lyric":oem.lyricSource;
                }
                if(text.isEmpty()){
                    text=lyrics.cached(title,artist,duration);
                    source=text.isEmpty()?"":"lyrics-resolver";
                    if(text.isEmpty())lyrics.request(title,artist,duration);
                }
                LyricTimelineProvider.Result timed=timeline.resolve(title,artist,duration,
                        pkg,text,mediaId(m));
                // Change-only diagnostic: the snapshot runs several times a second, and "the card
                // says 当前音源未提供歌词" is the report this pipeline gets. One line per distinct
                // answer is enough to tell "no document" apart from "document never reached Dart".
                String lyricTrace=timed.key+"\u0000"+timed.isEmpty()+"\u0000"+timed.label
                        +"\u0000"+timed.timeline.lineCount();
                if(!lyricTrace.equals(lastLyricTrace)){
                    lastLyricTrace=lyricTrace;
                    UniLog.i(LogTags.MEDIA,"lyric/document","title",title,"textLen",text.length(),
                        "mediaId",mediaId(m),"duration",duration,"docKey",timed.key,
                        "words",timed.wordTimed,"lines",timed.timeline.lineCount(),
                        "label",timed.label,"catalogFailures",LyricCatalog.describeFailures());
                }
                boolean casting=p!=null&&p.getState()==PlaybackState.STATE_PLAYING;
                // The document must belong to the track being painted. Every cache on the way here
                // is keyed by title|artist|seconds, but a single slip — a retained track, a
                // catalog answer that lands after the user skipped — would put the previous
                // song's words on the glass, which reads as a lyric engine that is one track
                // behind. Refuse the mismatch and say so in the log instead.
                String wantKey=LyricCatalog.key(title,artist,duration);
                boolean docOwned=timed.key.isEmpty()||timed.key.equals(wantKey);
                if(!docOwned)UniLog.fail(LogTags.LYRIC,"lyric/mismatch","want",wantKey,"got",timed.key,"title",title,"artist",artist);
                LyricTimelineProvider.Result timed2=docOwned?timed:LyricTimelineProvider.Result.EMPTY;
                // Fallback only when no synced/word-timed catalogue timeline is available yet,
                // so a single live line from wecarflow never suppresses full QRC/LRC resolution.
                if(text.isEmpty()&&timed2.isEmpty()){
                    if(!inlineLyric.isEmpty()){
                        text=inlineLyric;
                        source="wecarflow-cur-lyric";
                    }else if(isOemPkg&&oem!=null&&oem.available&&!oem.lyricSentence.isEmpty()
                            &&OemMediaMetadata.sameTrack(title,artist,cleanMetadata(oem.title),cleanMetadata(oem.artist))){
                        text=oem.lyricSentence;
                        source="oem-lyric-sentence";
                    }
                }
                noteLyricSource(source,title,artist,duration);
                // 原车 getLyric()/getLyricContent() 也吃这份歌词：仪表那边就不用自己找了。
                clusterLyric=text;
                // Same sample for the card and for the cast window on another display, so
                // both fill edges come from one clock reading instead of two.
                long castAt=System.currentTimeMillis();
                // The user-tuned offset shifts the clock, not the document: the card and the
                // cast panel both read this position, so a correction applies to both.
                long offsetMs=LyricOffset.forTrack(title,artist);
                long castPosition=Math.max(0,position(p)+offsetMs);
                LyricCast.publish(title,artist,timed2.label,timed2.timeline,casting,
                        castPosition,castAt,p==null?1f:p.getPlaybackSpeed());
                boolean positionKnown=p!=null&&p.getPosition()>=0;
                float speed=p==null?0f:p.getPlaybackSpeed();
                String trackKey=controller.getPackageName()+"\u0000"+title+"\u0000"+artist+"\u0000"+duration+"\u0000"+offsetMs;
                long expectedPos=anchorPositionMs;
                if(anchorPlaying&&anchorSampledAtMs>0&&castAt>=anchorSampledAtMs){
                    expectedPos+=Math.round((castAt-anchorSampledAtMs)*anchorSpeed);
                }
                if(!trackKey.equals(anchorTrackKey)||casting!=anchorPlaying||positionKnown!=anchorPositionKnown
                        ||Math.abs(speed-anchorSpeed)>0.001f||anchorSampledAtMs<=0||Math.abs(castPosition-expectedPos)>250){
                    anchorTrackKey=trackKey;
                    anchorPlaying=casting;
                    anchorPositionKnown=positionKnown;
                    anchorSpeed=speed;
                    anchorPositionMs=castPosition;
                    anchorSampledAtMs=castAt;
                }
                j.put("lyrics",text).put("lyricsSource",source)
                    .put("durationMs",duration)
                    // 发锚点，不发本次原始采样：两次快照之间 Dart 侧按 speed 外推，
                    // 歌词与进度才不会每 80ms 跳一下。anchor* 就是上面刚算出来的那组。
                    .put("positionMs",anchorPositionMs).put("positionKnown",positionKnown)
                    .put("sampledAtMs",anchorSampledAtMs)
                    .put("speed",speed);
                // 一定要写这三项，哪怕空。以前是「有文档才 put」，Dart 侧读到的仍是上一首的
                // JSON，换到一首没词源的歌就整首停在上一首的词上 —— 看起来像歌词全错。
                j.put("lyricTimeline",timed2.isEmpty()?"":timed2.json)
                    .put("lyricTimelineLabel",timed2.isEmpty()?"":timed2.label)
                    .put("lyricTimelineWords",!timed2.isEmpty()&&timed2.wordTimed);
                netease.augmentSnapshot(j);
                if(!text.isEmpty())j.put("lyricsReason","");
            } else if(isUsbActive()){
                officialBridge.refreshOemPlayback(false);
                OfficialMediaBridge.OemPlayback oem=officialBridge.latestOemPlayback();
                if(oem!=null&&oem.available&&MediaSourcePolicy.isOemUsbPlayback(oem.sourceType,oem.packageName)){
                    populateUsbSnapshot(j,oem);
                }else{
                    j.put("source",defaultOemMultimediaPackage()).put("sourceLabel","USB 音乐")
                        .put("reason","等待 USB 媒体播放信息");
                }
            } else {
                String savedSource=lastTrackPrefs.getString("source", "");
                String savedTitle=lastTrackPrefs.getString("title", "");
                boolean onlineLocked=isOnlineLocked();
                boolean accepts=!isNativeOemSource()&&(clusterSourceLock==DimMediaBridge.SOURCE_BLUETOOTH
                        ?MediaSourcePolicy.isBluetoothSource(savedSource)
                        :(onlineLocked
                            ?MediaSourcePolicy.isSelectableOnlineSource(savedSource,context.getPackageName())
                            :"auto".equals(preferred)||preferred.equals(savedSource)));
                if(accepts&&!savedSource.isEmpty()&&!savedTitle.isEmpty()){
                    j.put("source",savedSource).put("sourceLabel",sourceLabel(savedSource))
                        .put("title",savedTitle).put("artist",lastTrackPrefs.getString("artist", ""))
                        .put("collection",lastTrackPrefs.getString("album", ""))
                        .put("durationMs",lastTrackPrefs.getLong("duration",0))
                        .put("positionMs",lastTrackPrefs.getLong("position",0))
                        .put("positionKnown",false).put("cached",true)
                        .put("reason","播放器未连接，显示上次播放");
                }
            }
            // 收藏态 / 播放模式 / 能力：**有无会话都要报告**——
            // 界面据此决定亮不亮那两个按钮（没有会话 → 一律不支持 → 按钮不画）。
            actions.augmentSnapshot(j);
        }catch(Exception failed){
            // A snapshot that dies halfway is the worst kind: the UI keeps the title it already
            // received and shows "当前音源未提供歌词" for a track whose lyrics were fine, with
            // nothing in the log to say why. Name the failure and the stage it reached.
            String trace=android.util.Log.getStackTraceString(failed);
            if(trace.length()>700)trace=trace.substring(0,700);
            UniLog.fail(LogTags.MEDIA,"media/snapshot fail","error",
                failed.getClass().getSimpleName(),"title",j.optString("title"),
                "hasLyrics",j.has("lyrics"),"hasTimeline",j.has("lyricTimeline"),
                "trace",trace.replace('\n',' '));
        }return j;
    }
    private void populateUsbSnapshot(JSONObject j,OfficialMediaBridge.OemPlayback oem)throws Exception{
        String srcPkg=!oem.packageName.isEmpty()?oem.packageName:defaultOemMultimediaPackage();
        String title=cleanMetadata(oem.title);
        String artist=cleanMetadata(oem.artist);
        String album=cleanMetadata(oem.album);
        long duration=Math.max(0L,oem.durationMs);
        j.put("available",true).put("playing",oem.playing)
            .put("source",srcPkg).put("sourceLabel","USB 音乐")
            .put("title",title).put("artist",artist).put("collection",album)
            .put("cached",false).put("reason","")
            .put("artwork",oem.artworkBase64)
            .put("canNext",true).put("canPrevious",true).put("canToggle",true).put("canSeek",false);
        String text=oem.lyricText;
        String source=oem.lyricSource;
        if(text.isEmpty()&&!title.isEmpty()){
            text=lyrics.cached(title,artist,duration);
            source=text.isEmpty()?"":"lyrics-resolver";
            if(text.isEmpty())lyrics.request(title,artist,duration);
        }
        if(text.isEmpty()&&!oem.lyricSentence.isEmpty()){
            text=oem.lyricSentence;
            source="oem-lyric-sentence";
        }
        noteLyricSource(source,title,artist,duration);
        clusterLyric=text;
        LyricTimelineProvider.Result timed=timeline.resolve(title,artist,duration,srcPkg,text,"");
        String wantKey=LyricCatalog.key(title,artist,duration);
        boolean docOwned=timed.key.isEmpty()||timed.key.equals(wantKey);
        LyricTimelineProvider.Result timed2=docOwned?timed:LyricTimelineProvider.Result.EMPTY;
        long now=System.currentTimeMillis();
        long offsetMs=LyricOffset.forTrack(title,artist);
        String trackKey=srcPkg+"\u0000"+title+"\u0000"+artist+"\u0000"+duration+"\u0000"+offsetMs;
        boolean playing=oem.playing;
        float speed=playing?1f:0f;
        long currentPos=anchorPositionMs;
        if(anchorPlaying&&anchorSampledAtMs>0&&now>=anchorSampledAtMs){
            currentPos+=Math.round((now-anchorSampledAtMs)*anchorSpeed);
        }
        if(duration>0)currentPos=Math.min(duration,currentPos);
        if(!trackKey.equals(anchorTrackKey)){
            anchorTrackKey=trackKey;
            anchorPositionMs=Math.max(0L,offsetMs);
            anchorSampledAtMs=now;
            anchorPlaying=playing;
            anchorSpeed=speed;
        }else if(playing!=anchorPlaying||Math.abs(speed-anchorSpeed)>0.001f||anchorSampledAtMs<=0){
            anchorPositionMs=Math.max(0L,currentPos);
            anchorSampledAtMs=now;
            anchorPlaying=playing;
            anchorSpeed=speed;
        }
        boolean positionKnown=duration>0||playing;
        LyricCast.publish(title,artist,timed2.label,timed2.timeline,playing,anchorPositionMs,anchorSampledAtMs,speed);
        j.put("lyrics",text).put("lyricsSource",source)
            .put("durationMs",duration)
            .put("positionMs",anchorPositionMs).put("positionKnown",positionKnown)
            .put("sampledAtMs",anchorSampledAtMs)
            .put("speed",speed)
            .put("lyricTimeline",timed2.isEmpty()?"":timed2.json)
            .put("lyricTimelineLabel",timed2.isEmpty()?"":timed2.label)
            .put("lyricTimelineWords",!timed2.isEmpty()&&timed2.wordTimed)
            .put("lyricsReason",text.isEmpty()?"":"");
    }
    private void saveTrack(String source,MediaTextRetention.Track track,long position){
        String key=source+"\u0000"+track.title+"\u0000"+track.artist;
        long now=SystemClock.elapsedRealtime();
        if(key.equals(savedTrackKey)&&now-lastTrackWriteAt<30_000)return;
        savedTrackKey=key;lastTrackWriteAt=now;
        lastTrackPrefs.edit().putString("source",source).putString("title",track.title)
            .putString("artist",track.artist).putString("album",track.album)
            .putLong("duration",track.durationMs).putLong("position",Math.max(0,position)).apply();
        UniLog.d(LogTags.MEDIA,"已缓存上次播放的曲目","source",source,"title",track.title,"artist",track.artist);
    }
    private String artwork(String pkg,MediaMetadata m){
        if(!artworkDirty)return coverData;artworkDirty=false;
        if(m==null){lastCover=null;lastCoverKey="";coverData="";UniLog.skip(LogTags.MEDIA,"media/artwork","reason","no-metadata");return "";}
        Bitmap bitmap=resolvedArtwork(pkg,m);
        String key=coverKey(pkg,m);
        // onMetadataChanged / URI 解码会先把 bitmap 记进 lastCover。这时如果
        // 只凭引用相等就返回 coverData，封面还没压成 base64，界面会一直停在占位图。
        if(bitmap==lastCover&&key.equals(lastCoverKey)&&!coverData.isEmpty())return coverData;
        lastCover=bitmap;lastCoverKey=bitmap==null?"":key;coverData="";
        if(bitmap!=null&&!bitmap.isRecycled())try{
            float scale=Math.min(1f,256f/Math.max(bitmap.getWidth(),bitmap.getHeight()));
            Bitmap small=Bitmap.createScaledBitmap(bitmap,Math.max(1,(int)(bitmap.getWidth()*scale)),Math.max(1,(int)(bitmap.getHeight()*scale)),true);
            ByteArrayOutputStream bytes=new ByteArrayOutputStream();small.compress(Bitmap.CompressFormat.JPEG,80,bytes);
            coverData=Base64.encodeToString(bytes.toByteArray(),Base64.NO_WRAP);
            if(small!=bitmap)small.recycle();
        }catch(RuntimeException ignored){
            // The raw failure is worth keeping: the cover stays empty and
            // nobody would know whether the player sent one at all.
            UniLog.w(LogTags.MEDIA,"封面压缩失败","error",ignored.getClass().getSimpleName(),"reason",String.valueOf(ignored.getMessage()));
        }
        if(coverData.isEmpty())UniLog.skip(LogTags.MEDIA,"media/artwork","reason",bitmap==null?"no-artwork":"compress-failed");
        else UniLog.done(LogTags.MEDIA,"media/artwork","bytes",coverData.length());
        return coverData;
    }
    /** 播放器这首没给封面时的中性占位图（深色底 + 音符），不抢眼也不像报错。 */
    private Bitmap stubCover(){
        if(stub!=null&&!stub.isRecycled())return stub;
        try{
            int size=256;
            Bitmap bitmap=Bitmap.createBitmap(size,size,Bitmap.Config.ARGB_8888);
            android.graphics.Canvas canvas=new android.graphics.Canvas(bitmap);
            android.graphics.Paint paint=new android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG);
            paint.setShader(new android.graphics.LinearGradient(0,0,size,size,0xFF17222B,0xFF233543,android.graphics.Shader.TileMode.CLAMP));
            canvas.drawRect(0,0,size,size,paint);
            paint.setShader(null);
            paint.setColor(0x3320D5C4);paint.setStyle(android.graphics.Paint.Style.STROKE);paint.setStrokeWidth(3);
            canvas.drawCircle(size/2f,size/2f,size*0.32f,paint);
            paint.setColor(0xFF20D5C4);paint.setStyle(android.graphics.Paint.Style.FILL);
            paint.setTextAlign(android.graphics.Paint.Align.CENTER);
            paint.setTextSize(size*0.42f);
            paint.setTypeface(android.graphics.Typeface.DEFAULT_BOLD);
            android.graphics.Paint.FontMetrics metrics=paint.getFontMetrics();
            canvas.drawText("♪",size/2f,size/2f-(metrics.ascent+metrics.descent)/2f,paint);
            stub=bitmap;
        }catch(Throwable e){UniLog.w(LogTags.MEDIA,"占位封面创建失败",e);}
        return stub;
    }
    private Bitmap stub;
    /** 临时探针：给方向盘的会话标题加后缀，用来判断仪表读的是不是我们这条会话。 */
    /** 临时探针（已出结论：仪表不读我们这个会话，它读播放器自己的会话）。 */
    private static final boolean PROBE_MARKER=false;
    private boolean coverTrace=true;
    /** Logs the lyric source only when it changes: the snapshot runs on every
     *  tick, and the source itself does not change between ticks. */
    private String lastLyricTrace="";
    private void noteLyricSource(String source,String title,String artist,long durationMs){
        String track=title+"|"+artist;
        if(source.equals(lastLyricSource)&&track.equals(lastLyricTrack))return;
        lastLyricSource=source;lastLyricTrack=track;
        if(source.isEmpty())UniLog.i(LogTags.LYRIC,"当前曲目没有歌词来源","title",title,"artist",artist,"durationMs",durationMs);
        else UniLog.i(LogTags.LYRIC,"歌词来源已切换","source",source,"title",title,"artist",artist,"durationMs",durationMs);
    }
    /** The id the playing app uses for this recording; only meaningful to that catalogue. */
    /** Embedded lyric text per file path; a small map because tracks change rarely. */
    private static final Map<String,String> localTexts=new LinkedHashMap<String,String>();
    private static String mediaId(MediaMetadata metadata){
        try{
            String value=metadata==null?null:metadata.getString(MediaMetadata.METADATA_KEY_MEDIA_ID);
            if(value!=null&&!value.isEmpty()&&value.length()<=64)return value;
        }catch(RuntimeException ignored){}
        return "";
    }
    /**
     * Lyrics stored inside the audio file itself. A local track beats any catalogue: it is the
     * exact edit being played, it works offline, and it costs one bounded file read.
     */
    private static String localLyrics(MediaMetadata metadata,Bundle extras){
        String path=audioPath(metadata,extras);
        // audioPath answers null for every streamed track, and every netease/QQ/汽水 session is
        // streamed. The null check used to be missing, so the snapshot died in here with an NPE
        // the moment a player published no lyric text of its own — the catalogue was never asked,
        // and the card fell back to "当前音源未提供歌词" for songs whose lyrics resolve fine.
        if(path==null||path.isEmpty())return "";
        String cached=localTexts.get(path);
        if(cached!=null)return cached;
        String text="";
        try{text=EmbeddedLyricReader.read(new java.io.File(path));}catch(RuntimeException ignored){}
        if(localTexts.size()>8)localTexts.clear();
        localTexts.put(path,text);
        return text;
    }
    private static String audioPath(MediaMetadata metadata,Bundle extras){
        try{
            String raw=metadata==null?null:metadata.getString(MediaMetadata.METADATA_KEY_MEDIA_URI);
            if(raw!=null&&raw.startsWith("file://"))return raw.substring(7);
            String[] keys={"_data","path","file","android.media.metadata.PATH"};
            for(String key:keys){
                Object value=extras==null?null:extras.get(key);
                if(value instanceof CharSequence){
                    String value2=value.toString();
                    if(value2.startsWith("/"))return value2;
                    if(value2.startsWith("file://"))return value2.substring(7);
                }
            }
        }catch(RuntimeException ignored){}
        // 上面的分支全是「命中就 return」；走到这里说明元数据里没有可用的
        // 本地路径，返回 null 让调用方按「来源未知」处理。缺这一句方法就
        // 没有返回值，整个模块编译不过（2026-11-08 修复）。
        return null;
    }
    private static String readLyrics(MediaMetadata metadata,Bundle extras){
        String[] keys={"android.media.metadata.LYRICS","android.media.metadata.LYRIC","lyrics","lyric","lrc"};
        for(String key:keys){
            try{CharSequence value=metadata==null?null:metadata.getText(key);
                if(value!=null&&value.length()>0&&value.length()<=131072)return value.toString();
            }catch(RuntimeException ignored){}
            try{Object value=extras==null?null:extras.get(key);
                if(value instanceof CharSequence&&((CharSequence)value).length()>0&&((CharSequence)value).length()<=131072)return value.toString();
            }catch(RuntimeException ignored){}
        }
        return "";
    }
    private static long position(PlaybackState p){
        if(p==null||p.getPosition()<0)return 0;
        long value=p.getPosition();
        if(p.getState()==PlaybackState.STATE_PLAYING&&p.getLastPositionUpdateTime()>0)
            value+=(long)(Math.max(0,SystemClock.elapsedRealtime()-p.getLastPositionUpdateTime())*p.getPlaybackSpeed());
        return Math.max(0,value);
    }
    public boolean command(String action){
        return command(action,-1);
    }
    public boolean command(String action,long positionMs){
        boolean wasRestoring=bootRestore;
        cancelBootRestore();
        clearPlayFallback();
        PlaybackState current=controller==null?null:controller.getPlaybackState();
        if("pause".equals(action)||("toggle-play".equals(action)
                &&current!=null&&current.getState()==PlaybackState.STATE_PLAYING)){
            cancelPendingPlayback();
            onlineAudioIntended=false;
            lastUserPauseAt=SystemClock.elapsedRealtime();
        }
        // 「收藏 / 播放模式」不走传输控制：它们是会话能力，不是播放动作。
        // 放在 escalate() 之前：这两条不参与传输控制的落地记账。
        if("favorite-toggle".equals(action))return actions.toggleFavorite();
        if("play-mode-toggle".equals(action))return actions.cyclePlayMode();
        if(controller==null&&isUsbActive()){
            OfficialMediaBridge.OemPlayback oem=officialBridge.latestOemPlayback();
            String resolved="toggle-play".equals(action)?(oem!=null&&oem.playing?"pause":"play"):action;
            if("play".equals(resolved)||"pause".equals(resolved)||"next".equals(resolved)||"previous".equals(resolved)){
                int generation=playbackGeneration;
                boolean sent=officialBridge.sendInternalControl(resolved,false,()->{
                    if(isUsbActive())relayKey(resolved);
                },()->playbackGeneration==generation);
                if(sent){
                    UniLog.done(LogTags.MEDIA,"media/transport","action",action,"resolved",resolved,"route","oem-usb");
                    officialBridge.refreshOemPlayback(true);
                    return true;
                }
            }
        }
        String currentPkg=controller==null?"":controller.getPackageName();
        boolean useOemBluetooth=MediaSourcePolicy.isBluetoothSource(currentPkg)
                &&(nativeBluetoothOwned||officialBridge.isOemBluetoothActive()||isCurrentOemBluetoothSource());
        boolean allowGlobalRelay=MediaSourcePolicy.shouldAllowGlobalKeyRelay(
                currentPkg,isOnlineLocked(),context.getPackageName())
                &&!useOemBluetooth&&!NeteaseMediaAdapter.supports(controller);
        // 上一把同类指令超时没落地（传输控制回了没动）：这次直接换执行器，不再白按一遍。
        // 在线音乐严禁退化到全局 MEDIA_BUTTON 注入（会唤醒/切换回蓝牙）。
        if(allowGlobalRelay&&escalate(action))return true;
        boolean wantsPlay="play".equals(action)||("toggle-play".equals(action)
                &&(current==null||current.getState()!=PlaybackState.STATE_PLAYING));
        if(controller!=null&&isOnlinePlayer(currentPkg)){
            lastOnlineActionAt=SystemClock.elapsedRealtime();
            if(wantsPlay){
                if(wasRestoring&&bootSourceType==DimMediaBridge.SOURCE_ONLINE&&currentPkg.equals(bootOnlineSource)){
                    return selectOnline(controller);
                }
                onlineAudioIntended=true;
                pauseCompetingSourcesForOnline();
            }else{
                pauseBluetoothControllers(false);
            }
        }
        if(controller!=null&&MediaSourcePolicy.isOemMultimediaPackage(currentPkg)){
            lastOnlineActionAt=SystemClock.elapsedRealtime();
            if(wantsPlay){
                onlineAudioIntended=true;
                pauseCompetingSourcesForOemOnline();
                officialBridge.setOnlineLocked(false);
                officialBridge.yieldToNativeSource();
            }
        }
        if(controller==null){
            // A paused player may destroy its MediaSession while the launcher
            // keeps the last track visible. Play is the one command that can
            // restore the application; transport controls cannot target a
            // disconnected session.
            if("toggle-play".equals(action)||"play".equals(action)){
                if(clusterSourceLock==DimMediaBridge.SOURCE_BLUETOOTH
                        ||("auto".equals(preferred)&&savedSourceType==DimMediaBridge.SOURCE_BLUETOOTH)){
                    return playBluetooth(findBluetoothController());
                }
                if(isOemOnlineSelected()){
                    return selectOemOnline(resolvedOemOnlinePkg(),true);
                }
                // 还有别的播放器会话在，媒体键落得到实处，就不必把界面翻上来。
                // 一个会话都没有时（播放器自己把 session 撤了，只剩系统里那枚
                // 残留的 MediaButtonReceiver）注入只是空响：没有人会起播。
                // 这时拉起应用就是唯一能让用户听到声音的动作。
                if(allowGlobalRelay&&!observed.isEmpty()&&relayKey(action)){
                    UniLog.done(LogTags.MEDIA,"media/transport","action",action,"route","media-key","reason","no-active-session");
                    return true;
                }
                boolean launched=launchSavedSource();
                if(launched)UniLog.done(LogTags.MEDIA,"media/transport","action",action,"route","launch-source","reason","no-active-session");
                else UniLog.fail(LogTags.MEDIA,"media/transport","action",action,"route","launch-source","reason","no-launchable-source");
                return launched;
            }
            UniLog.fail(LogTags.MEDIA,"media/transport","action",action,"reason","no-active-session");
            return false;
        }
        if(NeteaseMediaAdapter.supports(controller)){
            boolean accepted=netease.command(action,positionMs);
            if(accepted&&wantsPlay)schedulePlayFallback(controller);
            if(accepted)UniLog.done(LogTags.MEDIA,"media/transport","action",action,"route","netease","source",controller.getPackageName());
            else UniLog.fail(LogTags.MEDIA,"media/transport","action",action,"route","netease","reason","rejected");
            return accepted;
        }
        if(useOemBluetooth){
            String resolved=resolveBluetoothAction(action,current);
            if(!resolved.isEmpty()){
                MediaController target=controller;
                int generation=playbackGeneration;
                boolean dispatched=officialBridge.sendInternalControl(resolved,false,
                    ()->fallbackBluetoothCommand(target,resolved,positionMs),()->playbackGeneration==generation);
                if(dispatched){
                    armEffect(action);
                    UniLog.done(LogTags.MEDIA,"media/transport","action",action,"resolved",resolved,"route","oem-internal","source",target.getPackageName());
                    return true;
                }
            }
        }
        if(MediaSourcePolicy.WECARFLOW_PACKAGE.equals(currentPkg)){
            String resolved=resolveBluetoothAction(action,current);
            // When wecarflow is paused it abandons AudioFocus and ignores MediaSession onPlay/onSkipToNext;
            // UpdateWidgetService (Messenger) resumes/skips directly without an AudioFocus gate or foreground popup.
            if(!resolved.isEmpty()&&(wantsPlay||!isActivelyPlaying(currentPkg,current))){
                int generation=playbackGeneration;
                if(sendWecarflowWidgetCommand(resolved)){
                    if(wantsPlay)scheduleOemOnlineConfirm(currentPkg,generation);
                    return true;
                }
            }
        }
        if(transport(action,positionMs)){if(allowGlobalRelay)armEffect(action);if(wantsPlay)schedulePlayFallback(controller);return true;}
        if(MediaSourcePolicy.isOemMultimediaPackage(currentPkg)){
            String resolved=resolveBluetoothAction(action,current);
            if(!resolved.isEmpty()){
                int generation=playbackGeneration;
                if(MediaSourcePolicy.WECARFLOW_PACKAGE.equals(currentPkg)&&sendWecarflowWidgetCommand(resolved)){
                    if(wantsPlay)scheduleOemOnlineConfirm(currentPkg,generation);
                    return true;
                }
                MediaController browserTarget=findControllableController(currentPkg);
                if(browserTarget!=null&&dispatchWecarflowAction(browserTarget,resolved)){
                    if(wantsPlay)scheduleOemOnlineConfirm(currentPkg,generation);
                    return true;
                }
                if(MediaSourcePolicy.WECARFLOW_PACKAGE.equals(currentPkg)&&ensureWecarflowBrowserConnected()){
                    pendingWecarflowAction=resolved;
                    if(wantsPlay)scheduleOemOnlineConfirm(currentPkg,generation);
                    UniLog.done(LogTags.MEDIA,"media/transport","action",action,"resolved",resolved,
                            "route","wecarflow-browser-pending","source",currentPkg);
                    return true;
                }
                if(wantsPlay)return launchOemOnlineMusic(currentPkg);
            }
            return false;
        }
        // 播放器没有可用的传输控制，或者根本不暴露 SKIP_TO_NEXT（酷狗车机版）：
        // 先走它自己的广播，再退回按键注入（仅限非在线音源）。
        return relayKey(action);
    }
    private static String resolveBluetoothAction(String action,PlaybackState p){
        if("play".equals(action)||"pause".equals(action)||"next".equals(action)||"previous".equals(action))return action;
        if("toggle-play".equals(action)){
            boolean playing=p!=null&&p.getState()==PlaybackState.STATE_PLAYING;
            return playing?"pause":"play";
        }
        return "";
    }
    private void fallbackBluetoothCommand(MediaController target,String action,long positionMs){
        if(controller==null||!controller.getSessionToken().equals(target.getSessionToken()))return;
        if("play".equals(action)&&isActivelyPlaying(target.getPackageName(),controller.getPlaybackState()))return;
        if(transport(action,positionMs)){
            armEffect(action);
            return;
        }
        relayKey(action);
    }
    /**
     * 同一类指令上一把超时没动：这次直接换按键注入，不再走传输控制。
     *
     * <p>播放类、换歌类分开记账（{@link SteeringKeyPolicy#kind}），所以「上一首没动」
     * 不会把「播放」也判成坏的。
     */
    private boolean escalate(String action){
        String kind=SteeringKeyPolicy.kind(action);
        if(kind.isEmpty())return false;
        if(!effects.shouldEscalate(kind,SystemClock.elapsedRealtime()))return false;
        if(!relayKey(action))return false;
        effects.noteEscalated();
        UniLog.i(LogTags.MEDIA,"上一把传输控制没落地，改走按键注入","action",action,"kind",kind);
        return true;
    }
    /** 指令送出后记一笔：由播放状态回调，或下一次同类按键结账。 */
    private void armEffect(String action){
        String kind=SteeringKeyPolicy.kind(action);
        if(kind.isEmpty())return;
        effects.arm(kind,fingerprint(),SystemClock.elapsedRealtime());
    }
    /** 「真的动了」的证据：播放状态 + 两秒粒度位置 + 曲目 + 时长。 */
    private String fingerprint(){
        MediaController target=controller;
        if(target==null)return"";
        PlaybackState p=target.getPlaybackState();
        MediaMetadata m=target.getMetadata();
        return MediaEffectTracker.fingerprint(
            p==null?0:p.getState(),
            p==null?-1:position(p),
            sessionTitle(target.getPackageName(),m),
            m==null?0:m.getLong(MediaMetadata.METADATA_KEY_DURATION));
    }
    /** 标准传输控制。拿不到对应能力时返回 false，由 {@link #relayKey} 接手。 */
    private boolean transport(String action,long positionMs){
        PlaybackState p=controller.getPlaybackState();
        if(p==null){
            UniLog.fail(LogTags.MEDIA,"media/transport","action",action,"reason","no-playback-state");
            return false;
        }
        long actions=p.getActions();MediaController.TransportControls t=controller.getTransportControls();
        if("next".equals(action)){
            if((actions&PlaybackState.ACTION_SKIP_TO_NEXT)==0)return false;
            t.skipToNext();return true;
        }
        if("previous".equals(action)){
            if((actions&PlaybackState.ACTION_SKIP_TO_PREVIOUS)==0)return false;
            t.skipToPrevious();return true;
        }
        if("seek".equals(action)){
            if(positionMs<0||(actions&PlaybackState.ACTION_SEEK_TO)==0)return false;
            MediaMetadata m=controller.getMetadata();long duration=m==null?0:m.getLong(MediaMetadata.METADATA_KEY_DURATION);
            t.seekTo(duration>0?Math.min(positionMs,duration):positionMs);return true;
        }
        if("toggle-play".equals(action)){
            if(p.getState()==PlaybackState.STATE_PLAYING){
                if((actions&(PlaybackState.ACTION_PAUSE|PlaybackState.ACTION_PLAY_PAUSE))==0){
                    UniLog.fail(LogTags.MEDIA,"media/transport","action",action,"reason","action-not-supported","actions",actions);
                    return false;
                }
                t.pause();UniLog.done(LogTags.MEDIA,"media/transport","action",action,"route","standard","source",controller.getPackageName());return true;
            }
            if((actions&(PlaybackState.ACTION_PLAY|PlaybackState.ACTION_PLAY_PAUSE))==0){
                UniLog.fail(LogTags.MEDIA,"media/transport","action",action,"reason","action-not-supported","actions",actions);
                return false;
            }
            t.play();UniLog.done(LogTags.MEDIA,"media/transport","action",action,"route","standard","source",controller.getPackageName());return true;
        }
        if("play".equals(action)){
            if((actions&(PlaybackState.ACTION_PLAY|PlaybackState.ACTION_PLAY_PAUSE))==0){
                UniLog.fail(LogTags.MEDIA,"media/transport","action",action,"reason","action-not-supported","actions",actions);
                return false;
            }
            t.play();UniLog.done(LogTags.MEDIA,"media/transport","action",action,"route","standard","source",controller.getPackageName());return true;
        }
        return false;
    }
    /**
     * 传输控制不可用时的兜底。酷狗车机版只认它自己的广播；其余播放器由系统注入
     * AOSP 媒体键，落点是当前焦点窗口。注入前先记一笔，回环会被
     * {@link #injectedEcho} 挡掉，同一次按键不会走两步。
     */
    private boolean relayKey(String action){
        int key=SteeringKeyPolicy.keyCode(action);
        if(key<0)return false;
        String source=controller==null?"":controller.getPackageName();
        if(kugou.send(source,key)){markInjected(action);return true;}
        if(!MediaSourcePolicy.shouldAllowGlobalKeyRelay(source,isOnlineLocked(),context.getPackageName())
                ||NeteaseMediaAdapter.supports(controller)){
            UniLog.skip(LogTags.MEDIA,"media/relay","reason","online-protected","action",action,"source",source);
            return false;
        }
        if(injector.inject(key)){
            markInjected(action);
            UniLog.i(LogTags.MEDIA,"方控按键注入","key",key,"action",action,"source",source);
            return true;
        }
        return false;
    }
    private void schedulePlayFallback(MediaController target){
        schedulePlayFallback(target,PLAY_CONFIRM_MS);
    }
    private void schedulePlayFallback(MediaController target,long delayMs){
        pendingPlayToken=target.getSessionToken();pendingPlaySource=target.getPackageName();pendingPlayStage=0;
        handler.removeCallbacks(playFallback);handler.postDelayed(playFallback,delayMs);
    }
    private void clearPlayFallback(){
        handler.removeCallbacks(playFallback);pendingPlayToken=null;pendingPlaySource="";pendingPlayStage=0;
    }
    private boolean sendPlay(MediaController target){
        if(target==null)return false;
        if(NeteaseMediaAdapter.supports(target))return netease.command("play");
        PlaybackState state=target.getPlaybackState();
        if(state==null||(state.getActions()&(PlaybackState.ACTION_PLAY|PlaybackState.ACTION_PLAY_PAUSE))==0)return false;
        target.getTransportControls().play();return true;
    }
    private boolean isCurrentOemBluetoothSource(){
        OfficialMediaBridge.OemPlayback oem=officialBridge.latestOemPlayback();
        return oem!=null&&oem.available&&oem.sourceType==DimMediaBridge.SOURCE_BLUETOOTH;
    }
    private boolean playBluetooth(MediaController target){
        if(isCurrentOemBluetoothSource()){
            int generation=playbackGeneration;
            if(officialBridge.sendInternalControl("play",false,()->{
                MediaController live=findBluetoothController();
                if(live!=null&&target!=null&&live.getSessionToken().equals(target.getSessionToken())
                        &&!isActivelyPlaying(live.getPackageName(),live.getPlaybackState())){
                    sendBluetoothSessionPlay(live);
                }
            },()->playbackGeneration==generation))return true;
        }
        return sendBluetoothSessionPlay(target);
    }
    private boolean sendBluetoothSessionPlay(MediaController target){
        try{return sendPlay(target);}catch(RuntimeException ignored){return false;}
    }
    private boolean launchSavedSource(){
        String source=preferred;
        if("auto".equals(source)||source.isEmpty()){
            source=savedSourceType==DimMediaBridge.SOURCE_ONLINE&&isOnlinePlayer(savedSource)
                    ?savedSource:lastTrackPrefs.getString("source","");
        }
        if(MediaSourcePolicy.isCallSession(source)||!launchSource(source))return false;
        if(isOnlinePlayer(source))lockOnlineTargetPendingSession(source);
        return true;
    }
    private boolean launchSource(String source){
        if(source==null||source.isEmpty())return false;
        try{
            Intent launch=context.getPackageManager().getLaunchIntentForPackage(source);
            if(launch==null)return false;
            context.startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            return true;
        }catch(RuntimeException e){return false;}
    }
    /**
     * 只撤「观察与上报」这一层，方控输入通道留在原地。
     *
     * <p>原车输入回调是原车给的授权，反注册以后要重新申请：中间那段窗口里按键是死的，
     * 而且下一轮 {@link #start()} 还得重走一遍 {@code requestKeysInterception}。
     * 桌面在后台、只剩底栏在跑的时候也会走到这里，那时候方向盘键照样该归桌面管，
     * 所以通道常驻、动作由 {@link #onSteeringAction} 的 {@code started} 判断把关。
     */
    public void stop(){
        started=false;clearPlayFallback();effects.clear();
        handler.removeCallbacks(oemPoll);
        abandonOemPreemptFocus();
        cancelPendingPlayback();
        disconnectWecarflowBrowser();
        try{manager.removeOnActiveSessionsChangedListener(sessions);}catch(Exception ignored){}
        dim.stop();officialBridge.stop();officialBridge.stopReader();select(null);steeringSession.setActive(false);
        UniLog.done(LogTags.MEDIA,"media/session","action","unbind","authorized",authorized,"steeringKeys",steeringKeys.installed());
    }
}

