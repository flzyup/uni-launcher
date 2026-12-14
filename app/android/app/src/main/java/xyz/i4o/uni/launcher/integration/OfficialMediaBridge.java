package xyz.i4o.uni.launcher.integration;

import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.ComponentName;
import android.content.ServiceConnection;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.Parcelable;
import android.content.pm.PackageManager;
import android.media.MediaMetadata;
import android.media.session.MediaController;
import android.media.session.PlaybackState;
import android.os.Handler;
import android.os.Looper;
import android.os.Parcel;
import android.os.SystemClock;
import android.util.Base64;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.core.MediaSourcePolicy;
import xyz.i4o.uni.launcher.integration.lyrics.EmbeddedLyricReader;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/** MediaCenter registration: DIM source selection and wheel callbacks do
 * not use Android MediaSession. Publish the selected supported player or the
 * active platform Bluetooth session; radio and USB remain with their owners.
 * OEM Binder calls run off the UI thread; synchronous getters use an immutable
 * cached sample and never wait for that same UI thread. */
public final class OfficialMediaBridge {
    public interface Commands {
        boolean send(String action,String source);
        default boolean setLoopMode(int loopMode,String source){return false;}
        default boolean setFavorite(boolean favorited,String source){return false;}
    }
    /** 收藏 / 播放模式的不可变快照（供 Binder 线程同步只读，绝不阻塞）。 */
    private static final class ActionState {
        static final ActionState EMPTY=new ActionState(false,false,false,0);
        final boolean supportCollect,collected,supportLoopMode;
        /** OEM 协议码：0=列表循环 1=单曲循环 2=随机播放。 */
        final int loopMode;
        ActionState(boolean supportCollect,boolean collected,boolean supportLoopMode,int loopMode){
            this.supportCollect=supportCollect;this.collected=collected;this.supportLoopMode=supportLoopMode;
            this.loopMode=Math.max(0,Math.min(2,loopMode));
        }
        @Override public boolean equals(Object o){
            if(this==o)return true;
            if(!(o instanceof ActionState))return false;
            ActionState that=(ActionState)o;
            return supportCollect==that.supportCollect&&collected==that.collected
                &&supportLoopMode==that.supportLoopMode&&loopMode==that.loopMode;
        }
    }
    private static final String AIDL_CLIENT_INTERFACE="ecarx.xsf.mediacenter.IMusicClient";
    private static final String AIDL_PLAYBACK_INTERFACE="ecarx.xsf.mediacenter.IMusicPlaybackInfo";
    static final int ONLINE=6;
    static final int BLUETOOTH=2;
    private final Context context;
    private final Commands commands;
    private final Runnable changed;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private volatile Sample sample=Sample.EMPTY;
    private volatile ActionState actionState=ActionState.EMPTY;
    private volatile boolean running,registered,playbackAccepted,playClaimed,apiReady;
    private volatile String reason="未连接原车媒体中心";
    /** 设置页「仪表同步」的开关，默认开。关掉即反注册解绑，仪表交回原车播放器。 */
    private volatile boolean enabled=true;
    /** 仪表已选择在线音乐或设置已锁定在线音源：严禁蓝牙样本覆盖仪表，并在蓝牙事件抖动时主动抢回在线音乐焦点。 */
    private volatile boolean onlineLocked;
    /** 用户显式打开了原车蓝牙界面（com.tencent.wecarflow）时由原车独占媒体中心焦点；冷启动未运行时不让空位。 */
    private volatile boolean nativeBluetoothOwned;
    private volatile int callbackCount;
    private volatile String lastCallback="";
    private volatile int generation;
    private volatile String onlineSource="";
    /** 无活跃会话时用于语音/方控冷启动接管的默认目标包名。 */
    private volatile String controlTarget="";
    private Object api,client,playback,wireClient,wirePlayback,mediaInfo;
    private Class<?> mediaInfoType;
    private String lastTrack="";
    private boolean waitingForSource;
    private final Runnable emptySource=()->{waitingForSource=false;sample=Sample.EMPTY;if(running)worker.execute(()->publish(Sample.EMPTY));};
    private volatile boolean bound;
    private ServiceConnection connection;
    private volatile boolean internalBound;
    private ServiceConnection internalConnection;
    private IBinder internalBinder;
    private volatile boolean readerRunning;
    private volatile OemPlayback oemPlayback=OemPlayback.EMPTY;
    private volatile long lastOemRefreshAt;
    private String lastOemArtKey="",lastOemArtBase64="",lastOemLyricKey="",lastOemLyricText="",lastOemLogKey="";
    private static final String INTERNAL_API_DESCRIPTOR="ecarx.xsf.mediacenter.IMediaCenterInternalApiSvc";
    private static final String ALL_PLAYBACK_INFO_DESCRIPTOR="ecarx.xsf.mediacenter.IAllPlaybackInfo";
    private static final String MUSIC_PLAYBACK_INFO_DESCRIPTOR="ecarx.xsf.mediacenter.IMusicPlaybackInfo";
    private static final int INTERNAL_TX_ALL_PLAYBACK_INFO=3;
    private static final int ALL_PLAYBACK_TX_CLIENT_TYPE=1;
    private static final int ALL_PLAYBACK_TX_MUSIC=2;
    static final int INTERNAL_TX_PLAY=4;
    static final int INTERNAL_TX_PAUSE=5;
    static final int INTERNAL_TX_NEXT=9;
    static final int INTERNAL_TX_PREVIOUS=10;
    private volatile Object token;
    private Class<?> apiType,clientType,playbackType;
    private boolean initialized;
    private String lastSource="";
    private boolean lastPlaying;
    private int registeredType=-1;
    private long lastProgressAt;
    /** 上次推给原车的封面版本：封面晚到（播放器后补图）时也要立刻重推一次。 */
    private int lastArtVersion;
    private boolean needsInitialClaim;
    /**
     * 抢占保底。原车媒体中心的焦点会被别的客户端抢走，而本地链路一个状态都没变，
     * {@link #publish} 因此不会重发，仪表上的卡片就悄悄换人了。
     * 只补不抢：焦点还在自己手上且音源未漂移时什么都不做，丢了才重新 requestPlay。
     */
    private static final long CLAIM_KEEPALIVE_MS=25_000;
    private static final long ONLINE_LOCKED_KEEPALIVE_MS=10_000;
    private static final long DEFEND_DEBOUNCE_MS=800;
    private volatile long lastDefendAt;
    private volatile String focusOwner="";
    private final Runnable keepalive=()->{
        if(!running||!registered||token==null)return;
        worker.execute(this::reclaim);
    };

    public OfficialMediaBridge(Context context,Commands commands,Runnable changed){
        this.context=context.getApplicationContext();this.commands=commands;this.changed=changed;
    }
    public void setOnlineSource(String source){
        String next=source==null?"":source;
        if(next.equals(onlineSource))return;
        onlineSource=next;
        if(running)worker.execute(()->publish(sample));
    }
    public void setOnlineLocked(boolean locked){
        if(onlineLocked==locked)return;
        onlineLocked=locked;
        if(running&&registered)scheduleKeepalive();
    }
    public void setNativeBluetoothOwned(boolean owned){
        if(nativeBluetoothOwned==owned)return;
        nativeBluetoothOwned=owned;
        if(owned&&sample.type==BLUETOOTH)yieldToNativeSource();
    }
    public boolean isOnlineLocked(){return onlineLocked;}
    static boolean isOemMediaClient(String owner){
        if(owner==null||owner.isEmpty())return false;
        return owner.contains(MediaSourcePolicy.WECARFLOW_PACKAGE)||owner.contains("com.geely.radio");
    }
    /**
     * Decide whether INTERNAL_TX_PAUSE can actually reach an OEM client on IP753.
     * IP753 omits queryCurrentFocusClient (focusOwner is ""), so an explicit OEM takeover
     * pause must not abort on an unknown focusOwner; however, when we ourselves are registered
     * with ONLINE and AllPlaybackInfo confirms ONLINE/ours is active, INTERNAL_TX_PAUSE would
     * target our own callback (or no client after unregister) rather than wecarflow.
     */
    static boolean shouldSendInternalPause(
            boolean registered,
            int currentSampleType,
            String focusOwner,
            boolean oemAvailable,
            int oemSourceType,
            String oemPackage,
            String ownPackage,
            boolean explicitOemTakeover){
        if(!registered)return true;
        if(currentSampleType==BLUETOOTH){
            return isOemMediaClient(focusOwner)
                    ||(explicitOemTakeover&&(focusOwner==null||focusOwner.isEmpty()));
        }
        if(!explicitOemTakeover)return isOemMediaClient(focusOwner);
        if(isOemMediaClient(focusOwner))return true;
        return oemAvailable&&oemSourceType>=0&&oemSourceType!=ONLINE
                &&(ownPackage==null||ownPackage.isEmpty()||!ownPackage.equals(oemPackage));
    }
    /** Yield Bluetooth only when user opened OEM BT or an OEM client actually owns MediaCenter focus. */
    static boolean shouldYieldBluetooth(boolean nativeBluetoothOwned,String focusOwner,int oemCurrentSourceType){
        if(nativeBluetoothOwned)return true;
        return isOemMediaClient(focusOwner);
    }
    /** Claim initial focus/source on cold boot even when paused if no active OEM client owns MediaCenter. */
    static boolean shouldClaimOnPublish(boolean playing,boolean needsInitialClaim,String focusOwner,String ownPackage,int oemCurrentSourceType){
        if(playing)return true;
        if(!needsInitialClaim)return false;
        if(isOemMediaClient(focusOwner))return false;
        boolean ownerIsUs=focusOwner!=null&&!focusOwner.isEmpty()&&ownPackage!=null&&!ownPackage.isEmpty()&&focusOwner.contains(ownPackage);
        if(ownerIsUs||focusOwner==null||focusOwner.isEmpty()||"null".equals(focusOwner))return true;
        return oemCurrentSourceType<=0;
    }
    /** When Online Music is locked on the cluster/settings, reject Bluetooth samples outright. */
    static boolean shouldRejectSample(boolean onlineLocked,int sampleType){
        return onlineLocked&&sampleType==BLUETOOTH;
    }
    /** When a background Bluetooth session fires AVRCP events while Online is active/locked, defend cluster focus. */
    static boolean shouldDefendOnline(boolean onlineLocked,int currentSampleType,boolean sampleAvailable,boolean samplePlaying){
        return sampleAvailable&&currentSampleType==ONLINE&&(onlineLocked||samplePlaying);
    }
    /** Reclaim cluster focus if OEM focus drifted away from us OR MediaCenter source type drifted away from ONLINE. */
    static boolean shouldReclaimOnline(boolean onlineLocked,int currentSampleType,String focusOwner,String ownPackage,int oemCurrentSourceType){
        boolean ownerIsUs=focusOwner!=null&&!focusOwner.isEmpty()&&ownPackage!=null&&!ownPackage.isEmpty()&&focusOwner.contains(ownPackage);
        if(!ownerIsUs)return true;
        return (onlineLocked||currentSampleType==ONLINE)&&oemCurrentSourceType>=0&&oemCurrentSourceType!=ONLINE;
    }
    /** Re-assert ONLINE source focus immediately when a background Bluetooth tick tries to steal the cluster card. */
    public void defendOnlineSource(){
        if(!running||!enabled)return;
        Sample current=sample;
        if(!shouldDefendOnline(onlineLocked,current.type,current.available,current.playing))return;
        long now=android.os.SystemClock.elapsedRealtime();
        if(now-lastDefendAt<DEFEND_DEBOUNCE_MS)return;
        lastDefendAt=now;
        worker.execute(()->{
            if(!running||!enabled||!registered||token==null)return;
            if(!shouldDefendOnline(onlineLocked,sample.type,sample.available,sample.playing))return;
            UniLog.i(LogTags.MEDIA,"防御蓝牙抢占，重申在线音乐仪表焦点","source",sample.source,"title",sample.title);
            claim();
            scheduleKeepalive();
        });
    }
    /** 设置默认语音/控制目标包名，使冷启动无活跃会话时也能提前注册并接管小咔播控。 */
    public void setControlTarget(String pkg){
        String next=pkg==null?"":pkg.trim();
        if(next.equals(controlTarget))return;
        controlTarget=next;
        if(running&&enabled)worker.execute(()->{
            if(!initialized)initialize();
            if(apiReady&&!registered&&!controlTarget.isEmpty())register();
        });
    }
    /** 更新收藏 / 播放模式缓存，供小咔状态查询（主线程/任意线程均可调用）。 */
    public void updateActionState(boolean supportCollect,boolean collected,boolean supportLoopMode,int loopMode){
        ActionState next=new ActionState(supportCollect,collected,supportLoopMode,loopMode);
        if(next.equals(actionState))return;
        actionState=next;
        if(!running||!registered||api==null||token==null||wirePlayback==null)return;
        final int session=generation;
        worker.execute(()->{
            if(!running||session!=generation||!registered||api==null||token==null)return;
            try{playbackAccepted=Boolean.TRUE.equals(invoke("updateMusicPlaybackState",token,wirePlayback));}
            catch(Exception|LinkageError ignored){}
        });
    }
    /** Claim the current sample's source without fabricating playback state. */
    public void claimCurrent(){
        if(!running||!enabled)return;
        worker.execute(()->{claim();scheduleKeepalive();});
    }
    /** 断言"当前音源是我"，并把播放信息重新推一遍。OEM Binder 调用，跑在 worker 上。 */
    private void claim(){
        if(!running||!enabled||!sample.available)return;
        if(shouldRejectSample(onlineLocked,sample.type))return;
        if(!initialized)initialize();
        if(!registered&&apiReady)register();
        if(!registered||token==null)return;
        try{
            playClaimed=Boolean.TRUE.equals(invoke("requestPlay",token));
            if(playClaimed){
                invoke("updateCurrentSourceType",token,sample.type);
                int artVersion=artworkVersion.get();
                pushPlaylist(sample);
                lastArtVersion=artVersion;
                playbackAccepted=Boolean.TRUE.equals(invoke("updateMusicPlaybackState",token,wirePlayback));
            }
            reason=playbackAccepted?"":"原车媒体未接受音源切换";
            notifyChanged();
        }catch(Exception|LinkageError e){reason="原车音源切换失败："+root(e).getClass().getSimpleName();android.util.Log.w("UniOemMedia",reason,e);}
    }
    /** 保底心跳：焦点丢了或原车音源类型漂移到蓝牙时重新抢占，一秒不多抢。 */
    private void reclaim(){
        if(!running||!enabled||!registered||token==null)return;
        try{
            if(shouldRejectSample(onlineLocked,sample.type)){scheduleKeepalive();return;}
            String owner=focusOwner();
            int oemSource=queryOemSourceType();
            if(oemSource<0&&oemPlayback.available)oemSource=oemPlayback.sourceType;
            if(!onlineLocked&&!sample.playing&&isOemMediaClient(owner)){
                UniLog.i(LogTags.MEDIA,"检测到原车客户端接管焦点，桌面让出媒体中心注册","owner",owner,"oemSource",oemSource);
                yieldToNativeSource();
                return;
            }
            if(!onlineLocked&&sample.type==BLUETOOTH){
                if(shouldYieldBluetooth(nativeBluetoothOwned,owner,oemSource)){
                    UniLog.i(LogTags.MEDIA,"检测到原车接管蓝牙焦点，桌面让出媒体中心注册","owner",owner,"oemSource",oemSource);
                    yieldToNativeSource();
                    return;
                }
                boolean ownerIsUs=owner!=null&&!owner.isEmpty()&&owner.contains(context.getPackageName());
                if((sample.playing&&(!ownerIsUs||(oemSource>=0&&oemSource!=BLUETOOTH)))
                        ||(!sample.playing&&oemSource<=0&&(owner==null||owner.isEmpty()||"null".equals(owner)))){
                    android.util.Log.i("UniOemMedia","claim keepalive bt focus="+(owner.isEmpty()?"unknown":owner)+" oemSource="+oemSource);
                    claim();
                }
                scheduleKeepalive();
                return;
            }
            if(!onlineLocked&&!sample.playing){
                if(oemSource<=0&&(owner==null||owner.isEmpty()||"null".equals(owner))){
                    android.util.Log.i("UniOemMedia","claim keepalive paused focus="+(owner.isEmpty()?"unknown":owner)+" oemSource="+oemSource);
                    claim();
                }
                scheduleKeepalive();
                return;
            }
            if(!shouldReclaimOnline(onlineLocked,sample.type,owner,context.getPackageName(),oemSource)){
                scheduleKeepalive();return;
            }
            android.util.Log.i("UniOemMedia","claim keepalive focus="+(owner.isEmpty()?"unknown":owner)+" oemSource="+oemSource);
            claim();
        }finally{scheduleKeepalive();}
    }
    private void scheduleKeepalive(){
        main.removeCallbacks(keepalive);
        if(running&&registered)main.postDelayed(keepalive,onlineLocked?ONLINE_LOCKED_KEEPALIVE_MS:CLAIM_KEEPALIVE_MS);
    }
    /**
     * 当前霸占原车媒体焦点的客户端。这辆车的 SDK 不一定有这个方法，
     * 查不到就返回空串——按"未知"处理，照样补抢。
     */
    private String focusOwner(){
        if(token==null)return "";
        try{focusOwner=String.valueOf(invoke("queryCurrentFocusClient",token));}
        catch(Exception|LinkageError ignored){focusOwner="";}
        return focusOwner;
    }
    /** 查询原车媒体中心当前音源类型；SDK 无此接口时返回 -1。 */
    private int queryOemSourceType(){
        if(api==null)return -1;
        for(String name:new String[]{"getCurrentSourceType","queryCurrentSourceType"}){
            try{
                Object v=invoke(name);
                if(v instanceof Number)return ((Number)v).intValue();
            }catch(Exception|LinkageError ignored){}
            if(token!=null){
                try{
                    Object v=invoke(name,token);
                    if(v instanceof Number)return ((Number)v).intValue();
                }catch(Exception|LinkageError ignored){}
            }
        }
        return -1;
    }
    private int[] sourceTypes(Sample current){
        if(!current.available)return !controlTarget.isEmpty()?new int[]{ONLINE}:new int[0];
        return !onlineSource.isEmpty()?new int[]{BLUETOOTH,ONLINE}:new int[]{current.type};
    }
    private String sourceTypesKey(Sample current){return java.util.Arrays.toString(sourceTypes(current));}
    private String registeredTypes="";
    public void update(MediaController controller){
        if(!enabled)return;
        boolean incomingBluetooth=controller!=null&&MediaSourcePolicy.isBluetoothSource(controller.getPackageName());
        if(incomingBluetooth&&onlineLocked){
            UniLog.d(LogTags.MEDIA,"忽略蓝牙取样：仪表已锁定在线音乐","source","com.android.bluetooth");
            return;
        }
        if(incomingBluetooth&&nativeBluetoothOwned){
            yieldToNativeSource();
            return;
        }
        Sample next=Sample.from(context,controller);
        if(shouldRejectSample(onlineLocked,next.type)){
            UniLog.d(LogTags.MEDIA,"忽略蓝牙取样：仪表已锁定在线音乐","source",next.source,"title",next.title);
            return;
        }
        if(!next.available&&running&&sample.available){
            if(!waitingForSource){waitingForSource=true;main.postDelayed(emptySource,2500);}return;
        }
        main.removeCallbacks(emptySource);waitingForSource=false;sample=next;
        UniLog.d(LogTags.MEDIA,"原车媒体取样","available",next.available,"playing",next.playing,"source",next.source,"title",next.title,"running",running,"registered",registered);
        if(!running)return;
        worker.execute(()->publish(next));
    }
    /** Publish a paused cached/idle fallback sample on cold boot before any controller connects so the cluster never shows "无媒体". */
    public void updateCachedFallback(String source,String title,String artist,String album,long durationMs){
        if(!enabled)return;
        String pkg=source==null||source.isEmpty()?MediaSourcePolicy.BLUETOOTH_PACKAGE:source;
        boolean bluetooth=MediaSourcePolicy.isBluetoothSource(pkg);
        if((onlineLocked&&bluetooth)||(bluetooth&&nativeBluetoothOwned))return;
        Intent intent=null;
        try{intent=context.getPackageManager().getLaunchIntentForPackage(pkg);}catch(RuntimeException ignored){}
        PendingIntent launch=intent==null?null:PendingIntent.getActivity(context,1,
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),PendingIntent.FLAG_UPDATE_CURRENT);
        String safeTitle=title!=null&&!title.trim().isEmpty()
            ?title
            :(bluetooth?"蓝牙音乐":"在线音乐");
        Sample next=new Sample(true,false,pkg,safeTitle,
            artist==null?"":artist,album==null?"":album,0,Math.max(0,durationMs),launch);
        main.removeCallbacks(emptySource);waitingForSource=false;sample=next;
        UniLog.d(LogTags.MEDIA,"原车媒体冷启动缓存取样","source",next.source,"title",next.title,"type",next.type,"running",running,"registered",registered);
        if(!running)return;
        worker.execute(()->publish(next));
    }
    public boolean isOemBluetoothActive(){
        return isOemMediaClient(focusOwner);
    }
    void yieldToNativeSource(){
        main.removeCallbacks(emptySource);
        waitingForSource=false;
        if(sample==Sample.EMPTY&&!registered)return;
        sample=Sample.EMPTY;
        if(running)worker.execute(()->{if(sample==Sample.EMPTY)release();});
    }
    static int internalTransactionFor(String action){
        if("play".equals(action))return INTERNAL_TX_PLAY;
        if("pause".equals(action))return INTERNAL_TX_PAUSE;
        if("next".equals(action))return INTERNAL_TX_NEXT;
        if("previous".equals(action))return INTERNAL_TX_PREVIOUS;
        return -1;
    }
    /**
     * 通过原车 IMediaCenterInternalApiSvc 透传蓝牙播控。
     * 上电开机后直接对 com.android.bluetooth 调 TransportControls.play() 会被原车
     * com.tencent.wecarflow(BTMusicManager) 判为 isBtExternal=false 并立刻补发 AVRCP PAUSE；
     * 先让出 UNI 注册再经原车内部播控通道触发 play，可让 BTMusicManager 正常接管焦点。
     */
    public boolean sendInternalControl(String action,Runnable onFallback){
        return sendInternalControl(action,false,onFallback);
    }
    public boolean sendInternalControl(String action,boolean explicitOemTakeover,Runnable onFallback){
        if(registered&&sample.type==BLUETOOTH&&!explicitOemTakeover&&!isOemMediaClient(focusOwner))return false;
        int tx=internalTransactionFor(action);
        IBinder binder=internalBinder;
        if(tx<0||binder==null||!binder.isBinderAlive())return false;
        worker.execute(()->{
            if("pause".equals(action)){
                OemPlayback latestOem=oemPlayback;
                String owner=focusOwner();
                if(!shouldSendInternalPause(registered,sample.type,owner,
                        latestOem.available,latestOem.sourceType,latestOem.packageName,
                        context.getPackageName(),explicitOemTakeover)){
                    UniLog.i(LogTags.MEDIA,"原车内部暂停跳过：当前非原车持有媒体焦点","focusOwner",owner,"oemSource",latestOem.sourceType);
                    return;
                }
            }
            boolean wasRegistered=registered;
            if(registered&&!explicitOemTakeover)release();
            int result=transactInternalInt(binder,tx);
            boolean ok=result>0;
            UniLog.i(LogTags.MEDIA,"原车内部播控通道","action",action,"tx",tx,"result",result,"ok",ok,"takeover",explicitOemTakeover);
            if(!ok){
                if(wasRegistered&&!registered&&sample.available)publish(sample);
                if(onFallback!=null)main.post(onFallback);
            }
        });
        return true;
    }
    private static int transactInternalInt(IBinder binder,int code){
        android.os.Parcel data=android.os.Parcel.obtain();
        android.os.Parcel reply=android.os.Parcel.obtain();
        try{
            data.writeInterfaceToken(INTERNAL_API_DESCRIPTOR);
            if(!binder.transact(code,data,reply,0))return -1;
            reply.readException();
            return reply.readInt();
        }catch(Exception|LinkageError e){
            return -1;
        }finally{
            reply.recycle();
            data.recycle();
        }
    }
    /**
     * 设置页「仪表同步」开关：关掉后立刻反注册并解绑原车媒体中心，仪表跟回原车播放器，
     * 桌面不再往上写曲目/封面/进度。重新打开时按当前音源重新注册。
     */
    public void setEnabled(boolean next){
        if(enabled==next)return;
        enabled=next;
        if(!next){stop();reason="仪表同步已关闭";notifyChanged();}
        else start();
    }
    public boolean enabled(){return enabled;}
    public OemPlayback latestOemPlayback(){return oemPlayback;}
    public void startReader(){
        readerRunning=true;
        worker.execute(this::bindInternalService);
    }
    public void stopReader(){
        readerRunning=false;
        oemPlayback=OemPlayback.EMPTY;
        worker.execute(()->{
            if(internalBound&&internalConnection!=null)try{context.unbindService(internalConnection);}catch(RuntimeException ignored){}
            internalBound=false;internalBinder=null;internalConnection=null;
        });
    }
    public void refreshOemPlayback(boolean force){
        if(!readerRunning)return;
        long now=SystemClock.elapsedRealtime();
        if(!force&&now-lastOemRefreshAt<250)return;
        lastOemRefreshAt=now;
        worker.execute(this::pollOemPlaybackOnWorker);
    }
    public void start(){
        if(!enabled)return;
        running=true;worker.execute(()->{initialize();publish(sample);});
    }
    public void stop(){
        running=false;generation++;
        main.removeCallbacks(keepalive);main.removeCallbacks(emptySource);waitingForSource=false;sample=Sample.EMPTY;worker.execute(()->{
            release();
            if(bound&&connection!=null)try{context.unbindService(connection);}catch(RuntimeException ignored){}
            bound=false;apiReady=false;initialized=false;api=null;connection=null;
        });
        UniLog.done(LogTags.MEDIA,"media/oem-session","action","unbind","tag","UniOemMedia");
    }
    private void bindInternalService(){
        if(internalBound&&internalConnection!=null)return;
        if(context.checkSelfPermission("ecarx.oem.permission.OPENAPI_MEDIACENTER_PERMISSION")!=PackageManager.PERMISSION_GRANTED)return;
        internalConnection=new ServiceConnection(){
            @Override public void onServiceConnected(ComponentName name,IBinder binder){
                if(!readerRunning)return;
                internalBinder=binder;
                worker.execute(OfficialMediaBridge.this::pollOemPlaybackOnWorker);
            }
            @Override public void onServiceDisconnected(ComponentName name){
                internalBinder=null;
                oemPlayback=OemPlayback.EMPTY;
                notifyChanged();
            }
        };
        try{
            internalBound=context.bindService(
                new Intent("ecarx.xsf.MEDIA_CENTER_INTERNAL_API_SERVICE")
                    .setComponent(new ComponentName("ecarx.xsf.mediacenter","ecarx.xsf.mediacenter.MediaCenterService")),
                internalConnection,Context.BIND_AUTO_CREATE);
        }catch(RuntimeException ignored){internalBound=false;}
    }
    private void notifyChanged(){main.post(changed);}
    private final java.util.Set<String> askedMethods=java.util.Collections.synchronizedSet(new java.util.TreeSet<>());
    private void initialize(){
        if(initialized||!running)return;
        initialized=true;
        UniLog.enter(LogTags.MEDIA,"media/oem-session","action","bind","tag","UniOemMedia");
        try{
            if(context.checkSelfPermission("ecarx.oem.permission.OPENAPI_MEDIACENTER_PERMISSION")!=PackageManager.PERMISSION_GRANTED){
                reason="原车媒体中心权限未授予";
                UniLog.fail(LogTags.MEDIA,"media/oem-session","reason","oem-permission-denied","permission","ecarx.oem.permission.OPENAPI_MEDIACENTER_PERMISSION");
                return;
            }
            ClassLoader loader=context.getClassLoader();
            try{apiType=Class.forName("com.ecarx.sdk.mediacenter.MediaCenterAPI",true,loader);}
            catch(ClassNotFoundException e){loader=context.createPackageContext("com.ecarx.systemui.plugin",Context.CONTEXT_INCLUDE_CODE|Context.CONTEXT_IGNORE_SECURITY).getClassLoader();apiType=Class.forName("com.ecarx.sdk.mediacenter.MediaCenterAPI",true,loader);}
            loader=apiType.getClassLoader();
            clientType=Class.forName("com.ecarx.sdk.mediacenter.IMusicClient",true,loader);
            playbackType=Class.forName("com.ecarx.sdk.mediacenter.IMusicPlaybackInfo",true,loader);
            mediaInfoType=Class.forName("com.ecarx.sdk.mediacenter.IMediaInfo",true,loader);
            final int session=generation;
            playback=Proxy.newProxyInstance(loader,new Class<?>[]{playbackType},(p,m,a)->session==generation?playbackValue(p,m,a):defaultValue(m.getReturnType()));
            mediaInfo=Proxy.newProxyInstance(loader,new Class<?>[]{mediaInfoType},(p,m,a)->session==generation?playbackValue(p,m,a):defaultValue(m.getReturnType()));
            client=Proxy.newProxyInstance(loader,new Class<?>[]{clientType},(p,m,a)->session==generation?clientValue(p,m,a):defaultValue(m.getReturnType()));
            // 原车到底会问封面相关的哪些方法，只能靠它自己调过来时记一笔。
            for(Method m:playbackType.getMethods())askedMethods.add("info."+m.getName());
            for(Method m:clientType.getMethods())askedMethods.add("client."+m.getName());
            // 原车究竟暴露了哪些字段（尤其封面叫什么）只能从运行时摸，编译期没有 SDK。
            StringBuilder info=new StringBuilder(),cli=new StringBuilder();
            for(Method m:playbackType.getMethods())info.append(info.length()==0?"":",").append(m.getName()).append(':').append(m.getReturnType().getSimpleName());
            for(Method m:clientType.getMethods())cli.append(cli.length()==0?"":",").append(m.getName());
            UniLog.i(LogTags.MEDIA,"原车媒体接口清单","info",info.toString(),"client",cli.toString());
            UniLog.d(LogTags.MEDIA,"原车媒体接口方法","playback",playbackType.getMethods().length,"client",clientType.getMethods().length);
            // 优先直接以 AIDL Binder 实现 IMusicClient / IMusicPlaybackInfo：
            // legacy MusicClientWrapper / PlaybackInfoWrapper 会把 onReplay / onExit / onCollect /
            // isSupportCollect / isCollected 全部拦成 "old interface not support" 返回 false。
            // 直走 AIDL Stub.asInterface(binder) 可完整响应全部 26+29 个原车事务。
            boolean aidlReady=false;
            try{
                Binder aidlPlaybackBinder=createAidlPlaybackBinder(session);
                Binder aidlClientBinder=createAidlClientBinder(session,aidlPlaybackBinder);
                wirePlayback=Class.forName(AIDL_PLAYBACK_INTERFACE+"$Stub",true,loader)
                    .getMethod("asInterface",IBinder.class).invoke(null,aidlPlaybackBinder);
                wireClient=Class.forName(AIDL_CLIENT_INTERFACE+"$Stub",true,loader)
                    .getMethod("asInterface",IBinder.class).invoke(null,aidlClientBinder);
                aidlReady=wireClient!=null&&wirePlayback!=null;
            }catch(Exception|LinkageError ignored){aidlReady=false;}
            if(!aidlReady){
                // IP753 declares the SDK's legacy IMusicClient wrapper constructor
                // package-private, although the wrapper itself is public.
                java.lang.reflect.Constructor<?> wrapClient=Class.forName("com.ecarx.sdk.mediacenter.MusicClientWrapper",true,loader).getDeclaredConstructor(clientType);
                wrapClient.setAccessible(true);wireClient=wrapClient.newInstance(client);
                wirePlayback=Class.forName("com.ecarx.sdk.mediacenter.PlaybackInfoWrapper",true,loader).getConstructor(playbackType).newInstance(playback);
            }
            UniLog.i(LogTags.MEDIA,"原车媒体桥初始化模式","aidlDirect",aidlReady);
            final ClassLoader serviceLoader=loader;
            connection=new ServiceConnection(){
                @Override public void onServiceConnected(ComponentName name,IBinder binder){
                    worker.execute(()->{
                        if(!running||session!=generation)return;
                        try{
                            apiType=Class.forName("ecarx.xsf.mediacenter.IMediaCenterSvc",true,serviceLoader);
                            api=Class.forName("ecarx.xsf.mediacenter.IMediaCenterSvc$Stub",true,serviceLoader).getMethod("asInterface",IBinder.class).invoke(null,binder);
                            apiReady=api!=null;register();publish(sample);
                        }catch(Exception|LinkageError e){reason="原车媒体Binder连接失败："+root(e).getClass().getSimpleName();UniLog.w(LogTags.MEDIA,reason,e,"tag","UniOemMedia","stage","binder-connect");UniLog.fail(LogTags.MEDIA,"media/oem-session","reason","binder-connect-failed","error",root(e).getClass().getSimpleName());notifyChanged();}
                    });
                }
                @Override public void onServiceDisconnected(ComponentName name){
                    if(session!=generation)return;
apiReady=false;registered=false;registeredType=-1;registeredTypes="";playbackAccepted=false;playClaimed=false;token=null;lastTrack="";lastArtVersion=0;artworkKey="";artworkUri=null;reason="原车媒体服务已断开";
                    UniLog.fail(LogTags.MEDIA,"media/oem-session","reason","service-disconnected","component",name==null?"":name.getPackageName());
                    notifyChanged();
                }
            };
            reason="正在连接原车媒体中心";
            bound=context.bindService(new Intent("ecarx.xsf.MEDIA_CENTER_SERVICE").setComponent(new ComponentName("ecarx.xsf.mediacenter","ecarx.xsf.mediacenter.MediaCenterService")),connection,Context.BIND_AUTO_CREATE);
            readerRunning=true;
            bindInternalService();
            if(!bound){reason="原车媒体中心未接受服务绑定";UniLog.fail(LogTags.MEDIA,"media/oem-session","reason","bind-refused","component","ecarx.xsf.mediacenter");notifyChanged();}
            else UniLog.done(LogTags.MEDIA,"media/oem-session","action","bind","bound",true,"tag","UniOemMedia");
        }catch(Exception|LinkageError e){reason="原车媒体接入失败："+root(e).getClass().getSimpleName();UniLog.w(LogTags.MEDIA,reason,e,"tag","UniOemMedia","stage","initialize");UniLog.fail(LogTags.MEDIA,"media/oem-session","reason","initialize-failed","error",root(e).getClass().getSimpleName());notifyChanged();}
    }
    private void register(){
        if(!running||!enabled||(!sample.available&&controlTarget.isEmpty())||registered||api==null){
            UniLog.d(LogTags.MEDIA,"原车媒体跳过注册","running",running,"enabled",enabled,
                "available",sample.available,"controlTarget",controlTarget,"registered",registered,"api",api!=null,"apiReady",apiReady);
            return;
        }
        try{
            token=invoke("registerMusic",wireClient);
            registered=token!=null;
            reason=registered?"":"原车媒体注册未返回令牌";
            if(registered){
                needsInitialClaim=true;
                registeredType=sample.available?sample.type:ONLINE;
                invoke("updateMediaSourceTypeList",token,sourceTypes(sample));
                registeredTypes=sourceTypesKey(sample);
                // 冷启动注册后立即声明音乐客户端焦点（不抢正在占焦点的原车收音机/爱趣听），
                // 否则 mediacenter 内部 clientType=-1，小咔 playCtrlPlay 等会返回 0。
                if(!isOemMediaClient(focusOwner())){
                    playClaimed=Boolean.TRUE.equals(invoke("requestPlay",token));
                    if(playClaimed){
                        needsInitialClaim=false;
                        invoke("updateCurrentSourceType",token,registeredType);
                        if(wirePlayback!=null){
                            playbackAccepted=Boolean.TRUE.equals(invoke("updateMusicPlaybackState",token,wirePlayback));
                        }
                    }
                }
            }
            UniLog.i(LogTags.MEDIA,"原车媒体注册结果","tag","UniOemMedia","registered",registered,"token",token!=null,"sourceType",registeredType);
            if(registered)UniLog.done(LogTags.MEDIA,"media/oem-session","action","register","sourceType",registeredType);
            else UniLog.fail(LogTags.MEDIA,"media/oem-session","action","register","reason","no-token");
            // 25 秒保底心跳：只在焦点已经不在自己手上时才重新抢占，见 requestPlay。
            if(registered)scheduleKeepalive();
        }catch(Exception|LinkageError e){reason="原车媒体注册失败："+root(e).getClass().getSimpleName();UniLog.w(LogTags.MEDIA,reason,e,"tag","UniOemMedia","stage","register");UniLog.fail(LogTags.MEDIA,"media/oem-session","action","register","reason","register-failed","error",root(e).getClass().getSimpleName());}
        notifyChanged();
    }
    private void publish(Sample next){
        if(!running||!enabled)return;
        if(next!=sample)return;
        if(shouldRejectSample(onlineLocked,next.type))return;
        if(!next.available){
            if(controlTarget.isEmpty()){if(registered)release();return;}
            if(!initialized)initialize();
            if(!registered&&apiReady)register();
            if(registered&&wirePlayback!=null&&(lastPlaying||!lastSource.isEmpty())){
                lastPlaying=false;lastSource="";lastTrack="";
                try{playbackAccepted=Boolean.TRUE.equals(invoke("updateMusicPlaybackState",token,wirePlayback));}
                catch(Exception|LinkageError ignored){}
            }
            return;
        }
        if(!initialized)initialize();
        if(!registered&&apiReady)register();
        if(!registered)return;
        try{
            String types=sourceTypesKey(next);
            if(registeredType!=next.type||!registeredTypes.equals(types)){invoke("updateMediaSourceTypeList",token,sourceTypes(next));registeredType=next.type;registeredTypes=types;needsInitialClaim=true;}
            boolean stateChanged=next.playing!=lastPlaying;
            boolean acquire=next.playing&&(!lastPlaying||!next.source.equals(lastSource));
            if(!acquire&&needsInitialClaim){
                String owner=focusOwner();
                int oemSource=queryOemSourceType();
                if(shouldClaimOnPublish(next.playing,needsInitialClaim,owner,context.getPackageName(),oemSource)){
                    acquire=true;
                }else{
                    needsInitialClaim=false;
                }
            }
            lastSource=next.source;lastPlaying=next.playing;
            if(acquire){
                needsInitialClaim=false;
                playClaimed=Boolean.TRUE.equals(invoke("requestPlay",token));
                if(playClaimed)invoke("updateCurrentSourceType",token,next.type);
            }
            int artVersion=artworkVersion.get();
            boolean artChanged=artVersion!=lastArtVersion;
            String track=next.source+"\n"+next.title+"\n"+next.artist+"\n"+next.duration;
            boolean trackChanged=!track.equals(lastTrack);
            // 封面往往晚于标题到达：封面更新或重新抢回焦点时也要重推播放队列，
            // 否则原车/仪表里的 IMediaInfo 还会一直拿着初次那张占位图 URI。
            if(shouldPushPlaylist(trackChanged,artChanged,acquire)){
                pushPlaylist(next);lastTrack=track;
            }
            boolean push=shouldPushPlayback(trackChanged,stateChanged,acquire,artChanged);
            if(push)lastArtVersion=artVersion;
            if(push)UniLog.enter(LogTags.MEDIA,"media/oem-playback","source",next.source,"trackChanged",trackChanged,"artChanged",artChanged,"stateChanged",stateChanged,"acquire",acquire);
            if(push)playbackAccepted=Boolean.TRUE.equals(invoke("updateMusicPlaybackState",token,wirePlayback));
            long now=android.os.SystemClock.elapsedRealtime();
            if(now-lastProgressAt>=1000){lastProgressAt=now;invoke("updateCurrentProgress",token,next.position);}
            reason=playbackAccepted?"":"原车媒体未接受播放信息";
            if(push){
                if(playbackAccepted)UniLog.done(LogTags.MEDIA,"media/oem-playback","source",next.source,"claimed",playClaimed);
                else UniLog.fail(LogTags.MEDIA,"media/oem-playback","reason","oem-rejected-playback","source",next.source);
            }
            UniLog.d(LogTags.MEDIA,"原车媒体播放信息同步","tag","UniOemMedia","playbackAccepted",playbackAccepted,"claimed",playClaimed);
        }catch(Exception|LinkageError e){reason="原车媒体同步失败："+root(e).getClass().getSimpleName();UniLog.w(LogTags.MEDIA,reason,e,"tag","UniOemMedia","stage","publish");UniLog.fail(LogTags.MEDIA,"media/oem-playback","reason","publish-failed","error",root(e).getClass().getSimpleName());}
    }
    private Object clientValue(Object proxy,Method method,Object[] args){
        Object object=objectMethod(proxy,method,args);if(object!=null)return object;
        Sample current=sample;
        switch(method.getName()){
            case "getCurrentProgress":return current.position;
            case "getCurrentSourceType":return current.available?current.type:-1;
            case "getMediaSourceTypeList":return sourceTypes(current);
            case "getMusicPlaybackInfo":return playback;
            // The standard session exposes a real current item, not necessarily the
            // player's complete queue. Supply only that item to DIM.
            case "getPlaylist":return current.available&&args!=null&&args.length>0&&args[0] instanceof Number&&((Number)args[0]).intValue()==current.type?Collections.singletonList(mediaInfo):Collections.emptyList();
            case "onNext":return dispatch("next");
            case "onPrevious":return dispatch("previous");
            case "onPlay":return dispatch("play");
            case "onPause":return dispatch("pause");
            case "onForward":return dispatch("forward");
            case "onRewind":return dispatch("rewind");
            case "onLoopModeChange":return dispatchLoopMode(args!=null&&args.length>0&&args[0] instanceof Number?((Number)args[0]).intValue():0);
            case "onReplay":return dispatch("replay");
            case "onExit":return dispatch("stop");
            case "onCollect":return dispatchFavorite(args==null||args.length<2||!(args[1] instanceof Boolean)||(Boolean)args[1]);
            case "onSourceSelected":
                if(args==null||args.length==0||!(args[0] instanceof Number))return false;
                return handleSourceSelected(((Number)args[0]).intValue());
            default:return defaultValue(method.getReturnType());
        }
    }
    private boolean handleSourceSelected(int selected){
        Sample current=sample;
        if(selected==ONLINE){
            String source=!onlineSource.isEmpty()?onlineSource:controlTarget;
            if(source==null||source.isEmpty())return false;
            int session=generation;
            main.post(()->{if(running&&session==generation)commands.send("select-online",source);});
            return true;
        }
        if(selected==BLUETOOTH){
            int session=generation;
            main.post(()->{if(running&&session==generation)commands.send("select-native",String.valueOf(selected));});
            return true;
        }
        if(MediaSourcePolicy.isNativeCarOnlySource(selected)||(onlineLocked&&selected==0)){
            int session=generation;
            boolean consume=onlineLocked;
            main.post(()->{if(running&&session==generation)commands.send("select-native",String.valueOf(selected));});
            // 在线音乐锁定时吃掉 USB/收音机回选（含 wecarflow 的 sourceType 0），
            // 避免媒体中心再转给 wecarflow 把音源抢回去。
            // 未锁定时仍返回 false，让原车客户端接到用户自己选的 USB。
            return consume;
        }
        if(!current.available)return false;
        if(selected==current.type)return dispatch("play");
        return false;
    }
    private boolean dispatch(String action){
        if(!running)return false;
        Sample current=sample;
        String source=current.available?current.source:controlTarget;
        if(source==null||source.isEmpty())return false;
        callbackCount++;lastCallback=action;
        UniLog.event(LogTags.MEDIA,"原车媒体透传播放控制","action",action,"tag","UniOemMedia","source",source,"hasSample",current.available);
        UniLog.enter(LogTags.MEDIA,"media/oem-transport","action",action,"source",source);
        final int session=generation;
        final boolean hadSample=current.available;
        main.post(()->{if(running&&session==generation&&(!hadSample||(sample.available&&source.equals(sample.source)))){
            boolean accepted=commands.send(action,source);
            if(accepted)UniLog.done(LogTags.MEDIA,"media/oem-transport","action",action,"source",source);
            else UniLog.fail(LogTags.MEDIA,"media/oem-transport","action",action,"source",source,"reason","not-accepted");
            changed.run();}});return true;
    }
    private boolean dispatchLoopMode(int loopMode){
        if(!running)return false;
        Sample current=sample;
        String source=current.available?current.source:controlTarget;
        if(source==null||source.isEmpty())return false;
        callbackCount++;lastCallback="loopMode:"+loopMode;
        UniLog.i(LogTags.MEDIA,"原车媒体播放模式回调","loopMode",loopMode,"source",source);
        final int session=generation;
        main.post(()->{if(running&&session==generation){commands.setLoopMode(loopMode,source);changed.run();}});
        return true;
    }
    private boolean dispatchFavorite(boolean favorited){
        if(!running)return false;
        Sample current=sample;
        String source=current.available?current.source:controlTarget;
        callbackCount++;lastCallback="collect:"+favorited;
        UniLog.i(LogTags.MEDIA,"原车媒体收藏回调","favorited",favorited,"source",source);
        final int session=generation;
        main.post(()->{if(running&&session==generation){commands.setFavorite(favorited,source==null?"":source);changed.run();}});
        return true;
    }
    private String lyricText(){
        java.util.function.Supplier<String> supplier=lyricSupplier;
        try{String text=supplier==null?null:supplier.get();return text==null?"":text;}
        catch(RuntimeException ignored){return "";}
    }
    private static void writeParcelable(Parcel reply,Parcelable value){
        if(reply==null)return;
        if(value!=null){reply.writeInt(1);value.writeToParcel(reply,Parcelable.PARCELABLE_WRITE_RETURN_VALUE);}
        else reply.writeInt(0);
    }
    /** 直通 AIDL {@code ecarx.xsf.mediacenter.IMusicPlaybackInfo} Binder（完整 29 项事务）。 */
    private Binder createAidlPlaybackBinder(final int session){
        return new Binder(){
            @Override protected boolean onTransact(int code,Parcel data,Parcel reply,int flags)throws android.os.RemoteException{
                if(code==INTERFACE_TRANSACTION){if(reply!=null)reply.writeString(AIDL_PLAYBACK_INTERFACE);return true;}
                if(code<1||code>29)return super.onTransact(code,data,reply,flags);
                data.enforceInterface(AIDL_PLAYBACK_INTERFACE);
                boolean active=session==generation;
                Sample s=active?sample:Sample.EMPTY;
                ActionState a=active?actionState:ActionState.EMPTY;
                if(reply==null)return true;
                reply.writeNoException();
                switch(code){
                    case 1:writeParcelable(reply,s.launch);break;
                    case 2:reply.writeString(s.title);break;
                    case 3:reply.writeString(s.artist);break;
                    case 4:reply.writeString(s.album);break;
                    case 5:case 6:case 12:case 24:case 25:case 26:reply.writeString("");break;
                    case 14:reply.writeString(active?lyricText():"");break;
                    case 7:reply.writeLong(s.duration);break;
                    case 8:reply.writeInt(0);break;
                    case 9:reply.writeInt(s.available?s.type:ONLINE);break;
                    case 10:case 15:case 17:reply.writeInt(0);break;
                    case 13:writeParcelable(reply,active?lyricUri():null);break;
                    case 11:reply.writeInt(s.playing?1:0);break;
                    case 16:writeParcelable(reply,active?artworkUri():null);break;
                    case 18:reply.writeInt(a.loopMode);break;
                    case 19:reply.writeInt(0);break;
                    case 20:reply.writeInt(a.supportCollect?1:0);break;
                    case 21:reply.writeInt(a.collected?1:0);break;
                    case 22:case 23:reply.writeInt(0);break;
                    case 27:reply.writeString(s.available?s.source:controlTarget);break;
                    case 28:reply.writeInt(a.supportLoopMode?1:0);break;
                    case 29:reply.writeInt(1);break;
                    default:reply.writeInt(0);break;
                }
                return true;
            }
        };
    }
    /** 直通 AIDL {@code ecarx.xsf.mediacenter.IMusicClient} Binder（完整 26 项事务）。 */
    private Binder createAidlClientBinder(final int session,final IBinder playbackBinder){
        return new Binder(){
            @Override protected boolean onTransact(int code,Parcel data,Parcel reply,int flags)throws android.os.RemoteException{
                if(code==INTERFACE_TRANSACTION){if(reply!=null)reply.writeString(AIDL_CLIENT_INTERFACE);return true;}
                if(code<1||code>26)return super.onTransact(code,data,reply,flags);
                data.enforceInterface(AIDL_CLIENT_INTERFACE);
                boolean active=session==generation;
                switch(code){
                    case 1:{boolean ok=active&&dispatch("play");if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    case 2:{boolean ok=active&&dispatch("pause");if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    case 3:{boolean ok=active&&dispatch("next");if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    case 4:{boolean ok=active&&dispatch("previous");if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    case 5:{boolean ok=active&&dispatch("forward");if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    case 6:{boolean ok=active&&dispatch("rewind");if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    case 7:{int mode=data.readInt();boolean ok=active&&dispatchLoopMode(mode);if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    case 8:{int src=data.readInt();boolean ok=active&&handleSourceSelected(src);if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    case 10:{if(reply!=null){reply.writeNoException();reply.writeStrongBinder(active?playbackBinder:null);}break;}
                    case 11:{if(reply!=null){reply.writeNoException();reply.writeIntArray(active?sourceTypes(sample):new int[0]);}break;}
                    case 12:{int src=active?(sample.available?sample.type:(registered?ONLINE:-1)):-1;if(reply!=null){reply.writeNoException();reply.writeInt(src);}break;}
                    case 13:{long pos=active?sample.position:0L;if(reply!=null){reply.writeNoException();reply.writeLong(pos);}break;}
                    case 14:{if(reply!=null){reply.writeNoException();reply.writeTypedList(Collections.<Parcelable>emptyList());}break;}
                    case 15:{data.readInt();boolean fav=data.readInt()!=0;boolean ok=active&&dispatchFavorite(fav);if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    case 18:{boolean ok=active&&dispatch("replay");if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    case 25:{String owner=data.readString();if(active&&owner!=null)focusOwner=owner;if(reply!=null)reply.writeNoException();break;}
                    case 26:{boolean ok=active&&dispatch("stop");if(reply!=null){reply.writeNoException();reply.writeInt(ok?1:0);}break;}
                    default:{if(reply!=null){reply.writeNoException();reply.writeInt(0);}break;}
                }
                return true;
            }
        };
    }
    /** 当前封面从哪来（MediaAdapter 注入）；原车要的是 URI，这里负责落盘 + 授权。 */
    private static volatile java.util.function.Supplier<Bitmap> artworkSupplier;
    /** 这张封面属于哪一首（标题|歌手|mediaId）：桥自己的 sample 可能落后半拍，命名以它为准。 */
    private static volatile java.util.function.Supplier<String> artworkOwner;
    static void artworkSource(java.util.function.Supplier<Bitmap> supplier,java.util.function.Supplier<String> owner){
        artworkSupplier=supplier;artworkOwner=owner;
    }
    /** 曲目或封面换了一份：让下一次 getArtwork 重新落盘，别把旧图当新的发出去。 */
    private static final java.util.concurrent.atomic.AtomicInteger artworkVersion=new java.util.concurrent.atomic.AtomicInteger(1);
    static void invalidateArtwork(){artworkVersion.incrementAndGet();}
    /** 可能来取封面的进程：原车媒体中心、仪表服务、诊断共享包。 */
    private static final String[] ARTWORK_READERS={"ecarx.xsf.mediacenter","se.cevt.dimsupportservice","ecarx.launcher3","com.ecarx.diagnostic"};
    static boolean shouldPushPlaylist(boolean trackChanged,boolean artChanged,boolean acquire){
        return trackChanged||artChanged||acquire;
    }
    static boolean shouldPushPlayback(boolean trackChanged,boolean stateChanged,boolean acquire,boolean artChanged){
        return trackChanged||stateChanged||acquire||artChanged;
    }
    static String artworkFileName(String owner,int version){
        String safeOwner=owner==null?"":owner;
        String key=safeOwner+"\u0000"+version;
        return "cover_"+Math.abs(key.hashCode())+".png";
    }
    private void pushPlaylist(Sample target)throws Exception{
        java.lang.reflect.Method wrap=Class.forName("com.ecarx.sdk.mediacenter.MediaBeanHelper",true,clientType.getClassLoader()).getDeclaredMethod("getIMediaList",java.util.List.class);
        wrap.setAccessible(true);
        Object queue=wrap.invoke(null,Collections.singletonList(mediaInfo));
        invoke("updatePlaylist",token,target.type,queue);
    }
    private String artworkKey="";
    private Uri artworkUri;
    private Uri artworkUri(){
        java.util.function.Supplier<Bitmap> supplier=artworkSupplier;
        Bitmap bitmap=null;
        try{bitmap=supplier==null?null:supplier.get();}catch(RuntimeException|OutOfMemoryError ignored){}
        if(bitmap==null||bitmap.isRecycled())return null;
        // 注意：不能拿位图的 identityHashCode 当 key —— MediaMetadata.getBitmap() 每次
        // 都新建一个 Bitmap，那样每次都会写出新文件、原车跟着重新下载同一张图。
        String owner="";
        try{owner=artworkOwner==null?"":String.valueOf(artworkOwner.get());}catch(RuntimeException ignored){}
        if(owner.isEmpty())owner=sample.title+"\u0000"+sample.artist;
        String key=owner+"\u0000"+artworkVersion.get();
        if(artworkUri!=null&&key.equals(artworkKey))return artworkUri;
        try{
            java.io.File dir=ArtworkFileProvider.dir(context);
            pruneArtwork(dir);
            String name=artworkFileName(owner,artworkVersion.get());
            java.io.File file=new java.io.File(dir,name);
            if(!file.isFile()||file.length()==0){
                // 原车读图的进程流量不大，但没必要塞原尺寸图：512px 已经足够清楚。
                Bitmap scaled=bitmap;
                int longest=Math.max(bitmap.getWidth(),bitmap.getHeight());
                if(longest>512){
                    float ratio=512f/longest;
                    scaled=Bitmap.createScaledBitmap(bitmap,Math.max(1,(int)(bitmap.getWidth()*ratio)),Math.max(1,(int)(bitmap.getHeight()*ratio)),true);
                }
                java.io.ByteArrayOutputStream bytes=new java.io.ByteArrayOutputStream();
                scaled.compress(Bitmap.CompressFormat.PNG,100,bytes);
                if(scaled!=bitmap)scaled.recycle();
                java.io.FileOutputStream out=new java.io.FileOutputStream(file);
                try{out.write(bytes.toByteArray());}finally{out.close();}
            }
            Uri uri=ArtworkFileProvider.uriFor(name);
            for(String reader:ARTWORK_READERS)
                try{context.grantUriPermission(reader,uri,Intent.FLAG_GRANT_READ_URI_PERMISSION);}catch(RuntimeException ignored){}
            artworkUri=uri;artworkKey=key;
            UniLog.i(LogTags.MEDIA,"封面 URI 已就绪","name",name,"title",sample.title,"bytes",file.length());
            return uri;
        }catch(Exception|OutOfMemoryError e){
            UniLog.w(LogTags.MEDIA,"封面 URI 生成失败","title",sample.title,"error",e.getClass().getSimpleName());
            return null;
        }
    }
    /** 当前歌词（MediaAdapter 注入）；原车 getLyric 要文件 URI，getLyricContent 要文本。 */
    private static volatile java.util.function.Supplier<String> lyricSupplier;
    static void lyricSource(java.util.function.Supplier<String> supplier){lyricSupplier=supplier;}
    private String lyricKey="";
    private Uri lyricUri;
    private Uri lyricUri(){
        java.util.function.Supplier<String> supplier=lyricSupplier;
        String text=null;
        try{text=supplier==null?null:supplier.get();}catch(RuntimeException ignored){}
        if(text==null||text.isEmpty())return null;
        String key=text.length()+"\u0000"+text.hashCode();
        if(lyricUri!=null&&key.equals(lyricKey))return lyricUri;
        try{
            java.io.File dir=ArtworkFileProvider.dir(context);
            String name="lyric_"+Math.abs(key.hashCode())+".lrc";
            java.io.File file=new java.io.File(dir,name);
            if(!file.isFile()||file.length()==0){
                java.io.FileOutputStream out=new java.io.FileOutputStream(file);
                try{out.write(text.getBytes("UTF-8"));}finally{out.close();}
            }
            Uri uri=ArtworkFileProvider.uriFor(name);
            for(String reader:ARTWORK_READERS)
                try{context.grantUriPermission(reader,uri,Intent.FLAG_GRANT_READ_URI_PERMISSION);}catch(RuntimeException ignored){}
            lyricUri=uri;lyricKey=key;
            UniLog.i(LogTags.MEDIA,"歌词 URI 已就绪","name",name,"chars",text.length());
            return uri;
        }catch(Exception e){
            UniLog.w(LogTags.MEDIA,"歌词 URI 生成失败","error",e.getClass().getSimpleName());
            return null;
        }
    }
    /** 每换一首/每换一张图就是一个文件，顺手把旧封面清掉，别把缓存堆满。 */
    private static void pruneArtwork(java.io.File dir){
        java.io.File[] files=dir.listFiles();
        if(files==null||files.length<24)return;
        java.util.Arrays.sort(files,(a,b)->Long.compare(a.lastModified(),b.lastModified()));
        for(int i=0;i<files.length-16;i++)if(files[i].isFile()&&!files[i].delete())break;
    }
    private Object playbackValue(Object proxy,Method method,Object[] args){
        Object object=objectMethod(proxy,method,args);if(object!=null)return object;
        Sample s=sample;
        // 仪表/原车要封面时会调到这里来；把真实被调用的方法名记下来（每个只记一次），
        // 用来确定 IMusicPlaybackInfo 上封面字段到底叫什么，而不是靠猜。
        if(askedMethods.add("called."+method.getName()))
            UniLog.d(LogTags.MEDIA,"原车媒体问字段","name",method.getName(),"type",method.getReturnType().getSimpleName());
        switch(method.getName()){
            case "getTitle":return s.title;
            case "getArtist":return s.artist;
            case "getAlbum":return s.album;
            case "getDuration":return s.duration;
            case "getPlayingItemPositionInQueue":return 0;
            case "getSourceType":return s.type;
            case "getPlaybackStatus":return s.playing?1:0;
            case "getLoopMode":return actionState.loopMode;
            case "isSupportCollect":return actionState.supportCollect;
            case "isCollected":return actionState.collected;
            case "isSupportLoopModeSwitch":return actionState.supportLoopMode;
            case "isSupportVrCtrlPlayStatus":return true;
            case "getLaunchIntent":return s.launch;
            case "getCurrentLyricSentence":case "getRadioFrequency":case "getRadioStationName":return "";
            case "getLyricContent":{java.util.function.Supplier<String> supplier=lyricSupplier;
                String text=null;try{text=supplier==null?null:supplier.get();}catch(RuntimeException ignored){}
                return text==null?"":text;}
            case "getLyric":return lyricUri();
            // 原车要的是 URI：getArtwork/getNextArtwork/getPreviousArtwork 全部指到同一张
            // content:// 上（当前只有一张封面），由 ArtworkFileProvider 只读提供，
            // 被读时会在日志里留下调用方包名。
            case "getArtwork":case "getNextArtwork":case "getPreviousArtwork":return artworkUri();
            default:return defaultValue(method.getReturnType());
        }
    }
    private void release(){
        main.removeCallbacks(keepalive);
        try{if(api!=null&&token!=null)invoke("unregister",token);}catch(Exception|LinkageError ignored){}
        token=null;registered=false;needsInitialClaim=false;registeredType=-1;registeredTypes="";playbackAccepted=false;playClaimed=false;lastSource="";lastTrack="";lastPlaying=false;lastArtVersion=0;artworkKey="";artworkUri=null;
    }
    private Object invoke(String name,Object... args)throws Exception{
        for(Method method:apiType.getMethods()){
            if(!name.equals(method.getName())||method.getParameterTypes().length!=args.length)continue;
            Class<?>[] types=method.getParameterTypes();boolean match=true;
            for(int i=0;i<types.length;i++){
                if(args[i]==null)continue;
                if(types[i]==int.class&&args[i] instanceof Integer||types[i]==long.class&&args[i] instanceof Long)continue;
                if(!types[i].isInstance(args[i])){match=false;break;}
            }
            if(match)return method.invoke(api,args);
        }
        throw new NoSuchMethodException(name);
    }
    public JSONObject snapshot(){
        JSONObject out=new JSONObject();try{out.put("registered",registered).put("playbackAccepted",playbackAccepted).put("playClaimed",playClaimed)
            .put("bound",bound).put("sourceType",sample.available?sample.type:-1).put("callbackCount",callbackCount).put("lastCallback",lastCallback)
            .put("focusOwner",focusOwner).put("keepaliveMs",onlineLocked?ONLINE_LOCKED_KEEPALIVE_MS:CLAIM_KEEPALIVE_MS)
            .put("onlineLocked",onlineLocked).put("enabled",enabled).put("reason",reason);}catch(Exception ignored){}return out;
    }
    static Object defaultValue(Class<?> type){
        if(type==boolean.class)return false;if(type==int.class)return 0;if(type==long.class)return 0L;if(type==float.class)return 0f;if(type==double.class)return 0d;return null;
    }
    private static Object objectMethod(Object proxy,Method method,Object[] args){
        if("hashCode".equals(method.getName()))return System.identityHashCode(proxy);
        if("equals".equals(method.getName()))return args!=null&&args.length>0&&proxy==args[0];
        if("toString".equals(method.getName()))return "UNI official media client";return null;
    }
    private static Throwable root(Throwable e){while(e.getCause()!=null&&e.getCause()!=e)e=e.getCause();return e;}
    private void pollOemPlaybackOnWorker(){
        if(!readerRunning)return;
        IBinder internal=internalBinder;
        if(internal==null||!internal.isBinderAlive()){
            if(oemPlayback!=OemPlayback.EMPTY){oemPlayback=OemPlayback.EMPTY;notifyChanged();}
            return;
        }
        IBinder all=transactBinder(internal,INTERNAL_API_DESCRIPTOR,INTERNAL_TX_ALL_PLAYBACK_INFO);
        if(all==null||!all.isBinderAlive()){
            if(oemPlayback!=OemPlayback.EMPTY){oemPlayback=OemPlayback.EMPTY;notifyChanged();}
            return;
        }
        int clientType=transactInt(all,ALL_PLAYBACK_INFO_DESCRIPTOR,ALL_PLAYBACK_TX_CLIENT_TYPE,-1);
        IBinder music=transactBinder(all,ALL_PLAYBACK_INFO_DESCRIPTOR,ALL_PLAYBACK_TX_MUSIC);
        if(music==null||!music.isBinderAlive()){
            if(oemPlayback!=OemPlayback.EMPTY){oemPlayback=OemPlayback.EMPTY;notifyChanged();}
            return;
        }
        String title=cleanOemText(transactString(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,2));
        String artist=cleanOemText(transactString(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,3));
        String album=cleanOemText(transactString(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,4));
        long durationMs=Math.max(0L,transactLong(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,7,0L));
        int sourceType=transactInt(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,9,-1);
        Uri mediaUri=transactUri(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,10);
        int playbackStatus=transactInt(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,11,-1);
        String lyricContent=cleanOemLyric(transactString(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,12));
        Uri lyricUri=transactUri(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,13);
        String lyricSentence=cleanOemLyric(transactString(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,14));
        Uri artworkUri=transactUri(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,16);
        String packageName=cleanOemText(transactString(music,MUSIC_PLAYBACK_INFO_DESCRIPTOR,27));
        String mediaPath=uriToFilePath(mediaUri);
        String artUriStr=artworkUri==null?"":artworkUri.toString();
        String lyricUriStr=lyricUri==null?"":lyricUri.toString();
        String artKey=artUriStr+"\u0000"+mediaPath+"\u0000"+title+"\u0000"+artist;
        String artworkBase64=artKey.equals(lastOemArtKey)?lastOemArtBase64:loadOemArtworkBase64(artworkUri,mediaPath);
        lastOemArtKey=artKey;lastOemArtBase64=artworkBase64;
        String resolvedLyric;
        String lyricSrc;
        if(!lyricContent.isEmpty()){
            resolvedLyric=lyricContent;
            lyricSrc="oem-mediacenter";
        }else{
            String lyricKey=lyricUriStr+"\u0000"+mediaPath;
            if(!lyricKey.equals(lastOemLyricKey)){
                lastOemLyricKey=lyricKey;
                String fromUri=readOemLyricUri(lyricUri);
                if(!fromUri.isEmpty()){
                    lastOemLyricText=fromUri;
                }else if(!mediaPath.isEmpty()){
                    lastOemLyricText=cleanOemLyric(EmbeddedLyricReader.read(new java.io.File(mediaPath)));
                }else{
                    lastOemLyricText="";
                }
            }
            resolvedLyric=lastOemLyricText;
            lyricSrc=resolvedLyric.isEmpty()?"":(!lyricUriStr.isEmpty()?"oem-lyric-uri":"embedded");
        }
        boolean hasData=sourceType>=0||!title.isEmpty()||!artist.isEmpty()||!packageName.isEmpty()||!mediaPath.isEmpty();
        OemPlayback next=hasData?new OemPlayback(
            true,clientType,sourceType,playbackStatus,playbackStatus==1,
            packageName,title,artist,album,durationMs,
            artUriStr,artworkBase64,resolvedLyric,lyricSrc,lyricSentence,mediaPath,
            System.currentTimeMillis()
        ):OemPlayback.EMPTY;
        String sig=next.signature();
        if(!sig.equals(lastOemLogKey)){
            lastOemLogKey=sig;
            UniLog.i(LogTags.MEDIA,"原车媒体读取",
                "sourceType",next.sourceType,"pkg",next.packageName,"status",next.playbackStatus,
                "title",next.title,"artist",next.artist,"durationMs",next.durationMs,
                "artBytes",next.artworkBase64.length(),"lyricChars",next.lyricText.length(),"path",next.mediaPath);
        }
        OemPlayback prev=oemPlayback;
        oemPlayback=next;
        if(!next.signature().equals(prev.signature())){
            notifyChanged();
        }
    }
    private static IBinder transactBinder(IBinder binder,String descriptor,int code){
        Parcel data=Parcel.obtain();Parcel reply=Parcel.obtain();
        try{
            data.writeInterfaceToken(descriptor);
            if(!binder.transact(code,data,reply,0))return null;
            reply.readException();
            return reply.readStrongBinder();
        }catch(Exception|LinkageError e){return null;}
        finally{reply.recycle();data.recycle();}
    }
    private static int transactInt(IBinder binder,String descriptor,int code,int fallback){
        Parcel data=Parcel.obtain();Parcel reply=Parcel.obtain();
        try{
            data.writeInterfaceToken(descriptor);
            if(!binder.transact(code,data,reply,0))return fallback;
            reply.readException();
            return reply.readInt();
        }catch(Exception|LinkageError e){return fallback;}
        finally{reply.recycle();data.recycle();}
    }
    private static long transactLong(IBinder binder,String descriptor,int code,long fallback){
        Parcel data=Parcel.obtain();Parcel reply=Parcel.obtain();
        try{
            data.writeInterfaceToken(descriptor);
            if(!binder.transact(code,data,reply,0))return fallback;
            reply.readException();
            return reply.readLong();
        }catch(Exception|LinkageError e){return fallback;}
        finally{reply.recycle();data.recycle();}
    }
    private static String transactString(IBinder binder,String descriptor,int code){
        Parcel data=Parcel.obtain();Parcel reply=Parcel.obtain();
        try{
            data.writeInterfaceToken(descriptor);
            if(!binder.transact(code,data,reply,0))return "";
            reply.readException();
            String v=reply.readString();
            return v==null?"":v;
        }catch(Exception|LinkageError e){return "";}
        finally{reply.recycle();data.recycle();}
    }
    private static Uri transactUri(IBinder binder,String descriptor,int code){
        Parcel data=Parcel.obtain();Parcel reply=Parcel.obtain();
        try{
            data.writeInterfaceToken(descriptor);
            if(!binder.transact(code,data,reply,0))return null;
            reply.readException();
            if(reply.readInt()!=0)return Uri.CREATOR.createFromParcel(reply);
            return null;
        }catch(Exception|LinkageError e){return null;}
        finally{reply.recycle();data.recycle();}
    }
    private static String cleanOemText(String value){
        if(value==null)return "";
        String t=value.trim();
        if(t.isEmpty())return "";
        String low=t.toLowerCase(java.util.Locale.ROOT);
        if("null".equals(low)||"unknown".equals(low)||"unknown artist".equals(low)||"unknown album".equals(low)||"unavailable".equals(low)||"not provided".equals(low)||"n/a".equals(low))return "";
        return t;
    }
    private static String cleanOemLyric(String value){
        if(value==null)return "";
        String t=value.trim();
        if(t.isEmpty()||"null".equalsIgnoreCase(t))return "";
        return t.length()<=131072?t:t.substring(0,131072);
    }
    private static String uriToFilePath(Uri uri){
        if(uri==null)return "";
        if("file".equalsIgnoreCase(uri.getScheme())){
            String p=uri.getPath();
            return p==null?"":p;
        }
        String raw=uri.toString();
        return raw.startsWith("/")?raw:"";
    }
    private String loadOemArtworkBase64(Uri artworkUri,String mediaPath){
        Bitmap bitmap=null;
        if(artworkUri!=null){
            try(InputStream in=context.getContentResolver().openInputStream(artworkUri)){
                if(in!=null)bitmap=BitmapFactory.decodeStream(in);
            }catch(Exception|OutOfMemoryError ignored){}
        }
        if(bitmap==null&&!mediaPath.isEmpty()){
            MediaMetadataRetriever retriever=new MediaMetadataRetriever();
            try{
                retriever.setDataSource(mediaPath);
                byte[] embedded=retriever.getEmbeddedPicture();
                if(embedded!=null&&embedded.length>0){
                    bitmap=BitmapFactory.decodeByteArray(embedded,0,embedded.length);
                }
            }catch(Exception|OutOfMemoryError ignored){}
            finally{try{retriever.release();}catch(Exception ignored){}}
        }
        if(bitmap==null||bitmap.isRecycled())return "";
        try{
            float scale=Math.min(1f,256f/Math.max(bitmap.getWidth(),bitmap.getHeight()));
            Bitmap small=Bitmap.createScaledBitmap(bitmap,Math.max(1,(int)(bitmap.getWidth()*scale)),Math.max(1,(int)(bitmap.getHeight()*scale)),true);
            ByteArrayOutputStream out=new ByteArrayOutputStream();
            small.compress(Bitmap.CompressFormat.JPEG,80,out);
            if(small!=bitmap)small.recycle();
            bitmap.recycle();
            return Base64.encodeToString(out.toByteArray(),Base64.NO_WRAP);
        }catch(RuntimeException|OutOfMemoryError ignored){
            return "";
        }
    }
    private String readOemLyricUri(Uri lyricUri){
        if(lyricUri==null)return "";
        try(InputStream in=context.getContentResolver().openInputStream(lyricUri)){
            if(in==null)return "";
            ByteArrayOutputStream out=new ByteArrayOutputStream();
            byte[] buf=new byte[4096];
            int n;
            int total=0;
            while((n=in.read(buf))!=-1){
                out.write(buf,0,n);
                total+=n;
                if(total>=131072)break;
            }
            return cleanOemLyric(new String(out.toByteArray(),StandardCharsets.UTF_8));
        }catch(Exception ignored){
            return "";
        }
    }
    public static final class OemPlayback {
        public static final OemPlayback EMPTY=new OemPlayback(false,-1,-1,-1,false,"","","","",0L,"","","","","","",0L);
        public final boolean available;
        public final int clientType;
        public final int sourceType;
        public final int playbackStatus;
        public final boolean playing;
        public final String packageName;
        public final String title;
        public final String artist;
        public final String album;
        public final long durationMs;
        public final String artworkUri;
        public final String artworkBase64;
        public final String lyricText;
        public final String lyricSource;
        public final String lyricSentence;
        public final String mediaPath;
        public final long sampledAtMs;
        OemPlayback(boolean available,int clientType,int sourceType,int playbackStatus,boolean playing,
                String packageName,String title,String artist,String album,long durationMs,
                String artworkUri,String artworkBase64,String lyricText,String lyricSource,
                String lyricSentence,String mediaPath,long sampledAtMs){
            this.available=available;this.clientType=clientType;this.sourceType=sourceType;
            this.playbackStatus=playbackStatus;this.playing=playing;this.packageName=packageName;
            this.title=title;this.artist=artist;this.album=album;this.durationMs=durationMs;
            this.artworkUri=artworkUri;this.artworkBase64=artworkBase64;this.lyricText=lyricText;
            this.lyricSource=lyricSource;this.lyricSentence=lyricSentence;this.mediaPath=mediaPath;
            this.sampledAtMs=sampledAtMs;
        }
        String signature(){
            return available+"|"+sourceType+"|"+playbackStatus+"|"+packageName+"|"+title+"|"+artist
                +"|"+album+"|"+durationMs+"|"+artworkUri+"|"+artworkBase64.length()+"|"+lyricText.length()
                +"|"+lyricSentence+"|"+mediaPath;
        }
    }
    private static final class Sample {
        static final Sample EMPTY=new Sample(false,false,"","","","",0,0,null);
        final boolean available,playing;final String source,title,artist,album;final long position,duration;final PendingIntent launch;final int type;
        Sample(boolean available,boolean playing,String source,String title,String artist,String album,long position,long duration,PendingIntent launch){this.available=available;this.playing=playing;this.source=source;this.title=title;this.artist=artist;this.album=album;this.position=position;this.duration=duration;this.launch=launch;this.type="com.android.bluetooth".equals(source)?BLUETOOTH:ONLINE;}
        static Sample from(Context context,MediaController c){
            if(c==null)return EMPTY;
            String pkg=c.getPackageName();
            // 以前这里只放行蓝牙 / 网易云 / QQ 音乐三家，其它播放器一律 EMPTY，
            // 结果洛雪（cn.toside.music.*）这类第三方播放器根本不会去原车媒体中心注册，
            // 仪表就没有媒体卡片、方控换歌也还在原车那边空转。现在除蓝牙按 BLUETOOTH
            // 处理，别的都按 sourceType=6（自定义源）注册，和 HY 的做法一致。
            if("".equals(pkg)||"ecarx.xsf.mediacenter".equals(pkg))return EMPTY;
            try{
                MediaMetadata m=c.getMetadata();PlaybackState p=c.getPlaybackState();
                Intent intent=context.getPackageManager().getLaunchIntentForPackage(pkg);
                PendingIntent launch=intent==null?null:PendingIntent.getActivity(context,1,intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),PendingIntent.FLAG_UPDATE_CURRENT);
                String title=text(m,MediaMetadata.METADATA_KEY_TITLE);
                if(title.isEmpty()&&MediaSourcePolicy.isBluetoothSource(pkg)&&p!=null)title="蓝牙音乐";
                return new Sample(p!=null,p!=null&&p.getState()==PlaybackState.STATE_PLAYING,pkg,title,text(m,MediaMetadata.METADATA_KEY_ARTIST),text(m,MediaMetadata.METADATA_KEY_ALBUM),p==null?0:Math.max(0,p.getPosition()),m==null?0:Math.max(0,m.getLong(MediaMetadata.METADATA_KEY_DURATION)),launch);
            }catch(RuntimeException e){return EMPTY;}
        }
        private static String text(MediaMetadata m,String key){String value=m==null?null:m.getString(key);return value==null?"":value;}
    }
}
