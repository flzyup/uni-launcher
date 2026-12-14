package xyz.i4o.uni.launcher.integration;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Binder;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * 小咔语音 → 原车 MediaCenter 的「音乐意图观察者」桥。
 *
 * <p>链路（移植自 CarDesk / lynkco-xiaoka-voice-media）：
 * <ul>
 *   <li>播放某首歌/歌手/我喜欢/推荐：{@code handlePlayMusic} → {@code IMusicIntentObserver} txn 2</li>
 *   <li>搜索：{@code handleSearchMusic} → {@code IMusicIntentObserver} txn 1</li>
 *   <li>打开/关闭音乐：{@code handleCtrlApp} → {@code IMusicIntentObserver} txn 3</li>
 *   <li>语音收藏：{@code playCtrlCollect} → {@code collectClient} txn 15 ({@code onCollect})</li>
 * </ul>
 *
 * <p>声明音源 {@code {-2, 6, 4399}}（哨兵 {@code 4399} 用于匹配 {@code mediacenter_v1f} 补丁门禁，
 * 避免被爱趣听截胡）；未打补丁或无 mediacenter 时静默降级，不影响其它功能。
 */
public final class VoiceMediaBridge {

    /** 语音音乐意图（对应 mediacenter 的 {@code r.d} / QMusicResult Parcelable）。 */
    public static final class Query {
        private static final Set<String> GENERIC_PLAY_TEXTS = Collections.unmodifiableSet(new HashSet<>(Arrays.asList(
                "播放音乐", "放首歌", "放歌", "听歌", "听音乐", "打开音乐", "音乐", "来首歌"
        )));

        public final int operation;
        public final String rawText;
        public final String song;
        public final String artist;
        public final String album;
        /** 音源类型：-2=默认在线，6=在线音乐，8=电台/新闻。 */
        public final int sourceType;
        /** 1=播放我喜欢，2=推荐，其它=-1/0 按关键词搜索播放。 */
        public final int targetPlayType;
        public final String category;

        public Query(
                int operation,
                String rawText,
                String song,
                String artist,
                String album,
                int sourceType,
                int targetPlayType,
                String category
        ) {
            this.operation = operation;
            this.rawText = rawText == null ? "" : rawText;
            this.song = song == null ? "" : song;
            this.artist = artist == null ? "" : artist;
            this.album = album == null ? "" : album;
            this.sourceType = sourceType;
            this.targetPlayType = targetPlayType;
            this.category = category == null ? "" : category;
        }

        /** 给 QQ 搜索用的关键词：「歌手 歌名」命中率最高，按可用字段降级并过滤泛指令。 */
        public String keyword() {
            List<String> parts = new ArrayList<>(2);
            String a = artist.trim();
            String s = song.trim();
            if (!a.isEmpty()) parts.add(a);
            if (!s.isEmpty()) parts.add(s);
            if (parts.isEmpty()) {
                String al = album.trim();
                if (!al.isEmpty()) parts.add(al);
            }
            if (parts.isEmpty()) {
                String c = category.trim();
                if (!c.isEmpty()) parts.add(c);
            }
            if (parts.isEmpty()) {
                String raw = rawText.trim();
                if (!raw.isEmpty() && !GENERIC_PLAY_TEXTS.contains(raw)) parts.add(raw);
            }
            if (parts.isEmpty()) return "";
            if (parts.size() == 1) return parts.get(0);
            return parts.get(0) + " " + parts.get(1);
        }
    }

    /** 桌面侧落点：把语音意图转成具体播放器动作。 */
    public interface Sink {
        void onSearch(Query query);
        void onPlay(Query query);
        void onCtrl(int cmd);
        void onCollect(boolean favorited);
    }

    /** mediacenter 补丁约定的哨兵音源号（据此识别桌面观察者）。 */
    private static final int SENTINEL_SOURCE = 4399;
    private static final int[] DECLARED_SOURCES = new int[]{-2, 6, SENTINEL_SOURCE};

    private static final String SVC_PACKAGE = "ecarx.xsf.mediacenter";
    private static final String SVC_CLASS = "ecarx.xsf.mediacenter.MediaCenterService";
    private static final String SVC_ACTION = "ecarx.xsf.MEDIA_CENTER_SERVICE";
    private static final String DESC_SVC = "ecarx.xsf.mediacenter.IMediaCenterSvc";
    private static final String DESC_OBS = "ecarx.xsf.mediacenter.vr.IMusicIntentObserver";
    private static final String DESC_CLIENT = "ecarx.xsf.mediacenter.IMusicClient";

    private static final int TXN_DECLARE = 23;
    private static final int TXN_CANCEL = 24;
    private static final int TXN_REGISTER_IN_MUSIC = 19;
    private static final int TXN_DECLARE_COLLECT = 15;

    /** 与 legacy SDK 的 registerMusic 口径一致，用空串包名注册以便收藏派发匹配。 */
    private static final String REGISTER_NAME = "";
    /** 重复声明若干次把历史遗留死 token 逐个剥离。 */
    private static final int DECLARE_REPEAT = 8;
    private static final int COLLECT_TYPE_MUSIC = 0;
    private static final long RECONNECT_DELAY_MS = 3_000L;

    private final Handler main = new Handler(Looper.getMainLooper());

    private volatile boolean running;
    private volatile IBinder binder;
    private Context appContext;
    private Sink sink;
    private volatile boolean declared;
    private volatile IBinder collectToken;
    private volatile boolean collectDeclared;

    private final Runnable reconnectTask = this::bind;

    private final IBinder.DeathRecipient deathRecipient = () -> {
        UniLog.w(LogTags.MEDIA, "语音媒体桥：mediacenter 进程退出，准备重连");
        binder = null;
        declared = false;
        collectToken = null;
        collectDeclared = false;
        if (running) main.postDelayed(reconnectTask, RECONNECT_DELAY_MS);
    };

    private final ServiceConnection conn = new ServiceConnection() {
        @Override
        public void onServiceConnected(ComponentName name, IBinder service) {
            if (!running || service == null) return;
            binder = service;
            try {
                service.linkToDeath(deathRecipient, 0);
            } catch (Exception ignored) {
            }
            declare(service);
            registerCollect(service);
        }

        @Override
        public void onServiceDisconnected(ComponentName name) {
            binder = null;
            declared = false;
            collectToken = null;
            collectDeclared = false;
            if (running) main.postDelayed(reconnectTask, RECONNECT_DELAY_MS);
        }
    };

    /** 观察者回调（mediacenter Binder 线程）：解析 → 回包 → 投递主线程。 */
    private final Binder observer = new Binder() {
        @Override
        protected boolean onTransact(int code, Parcel data, Parcel reply, int flags)
                throws android.os.RemoteException {
            if (code == INTERFACE_TRANSACTION) {
                if (reply != null) reply.writeString(DESC_OBS);
                return true;
            }
            if (code == 1 || code == 2) {
                data.enforceInterface(DESC_OBS);
                int present = data.readInt();
                Query query = present != 0 ? readQuery(data, code) : null;
                if (reply != null) {
                    reply.writeNoException();
                    reply.writeInt(1);
                }
                if (query != null) {
                    final boolean isSearch = code == 1;
                    main.post(() -> {
                        Sink s = sink;
                        if (s == null) return;
                        if (isSearch) s.onSearch(query);
                        else s.onPlay(query);
                    });
                }
                return true;
            }
            if (code == 3) {
                data.enforceInterface(DESC_OBS);
                final int cmd = data.readInt();
                if (reply != null) {
                    reply.writeNoException();
                    reply.writeInt(1);
                }
                main.post(() -> {
                    Sink s = sink;
                    if (s != null) s.onCtrl(cmd);
                });
                return true;
            }
            return super.onTransact(code, data, reply, flags);
        }
    };

    /** 收藏中继客户端（AIDL IMusicClient 的纯 Binder 实现，仅接管 txn 15 onCollect）。 */
    private final Binder collectClient = new Binder() {
        @Override
        protected boolean onTransact(int code, Parcel data, Parcel reply, int flags)
                throws android.os.RemoteException {
            if (code == INTERFACE_TRANSACTION) {
                if (reply != null) reply.writeString(DESC_CLIENT);
                return true;
            }
            data.enforceInterface(DESC_CLIENT);
            if (code == 15) {
                int type = data.readInt();
                final boolean favorited = data.readInt() != 0;
                if (reply != null) {
                    reply.writeNoException();
                    reply.writeInt(1);
                }
                UniLog.i(LogTags.MEDIA, "语音媒体桥：收到收藏回调", "type", type, "favorited", favorited);
                main.post(() -> {
                    Sink s = sink;
                    if (s != null) s.onCollect(favorited);
                });
                return true;
            }
            if (reply != null) {
                reply.writeNoException();
                switch (code) {
                    case 10:
                        reply.writeStrongBinder(null);
                        break;
                    case 11:
                        reply.writeIntArray(new int[0]);
                        break;
                    case 12:
                        reply.writeInt(0);
                        break;
                    case 13:
                        reply.writeLong(0L);
                        break;
                    case 14:
                        reply.writeTypedList(Collections.<Parcelable>emptyList());
                        break;
                    case 25:
                        break;
                    default:
                        reply.writeInt(0);
                        break;
                }
            }
            return true;
        }
    };

    public boolean isRunning() {
        return running;
    }

    public boolean isDeclared() {
        return declared;
    }

    public boolean isCollectDeclared() {
        return collectDeclared;
    }

    public JSONObject snapshot() {
        JSONObject out = new JSONObject();
        try {
            out.put("running", running)
                    .put("bound", binder != null)
                    .put("declared", declared)
                    .put("collectDeclared", collectDeclared);
        } catch (Exception ignored) {
        }
        return out;
    }

    /** 启动（幂等）：绑 mediacenter 并声明 {-2, 6, 4399}。 */
    public void start(Context context, Sink sink) {
        if (running || context == null || sink == null) return;
        Context app = context.getApplicationContext();
        this.appContext = app != null ? app : context;
        this.sink = sink;
        this.running = true;
        UniLog.i(LogTags.MEDIA, "语音媒体桥启动：向 mediacenter 声明音源 {-2,6}");
        bind();
    }

    /** 停止（幂等）：撤声明 + 解绑。 */
    public void stop() {
        if (!running) return;
        running = false;
        main.removeCallbacks(reconnectTask);
        IBinder b = binder;
        if (b != null) {
            if (declared) cancel(b);
            try {
                b.unlinkToDeath(deathRecipient, 0);
            } catch (Exception ignored) {
            }
        }
        binder = null;
        declared = false;
        collectToken = null;
        collectDeclared = false;
        Context ctx = appContext;
        if (ctx != null) {
            try {
                ctx.unbindService(conn);
            } catch (Exception ignored) {
            }
        }
        appContext = null;
        sink = null;
        main.removeCallbacksAndMessages(null);
        UniLog.i(LogTags.MEDIA, "语音媒体桥停止");
    }

    private void bind() {
        Context ctx = appContext;
        if (ctx == null || !running || binder != null) return;
        try {
            Intent intent = new Intent(SVC_ACTION)
                    .setComponent(new ComponentName(SVC_PACKAGE, SVC_CLASS));
            ctx.bindService(intent, conn, Context.BIND_AUTO_CREATE);
        } catch (Exception e) {
            UniLog.w(LogTags.MEDIA, "语音媒体桥：绑定 mediacenter 失败", e);
        }
    }

    private void declare(IBinder b) {
        boolean ok = false;
        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
            data.writeInterfaceToken(DESC_SVC);
            data.writeIntArray(DECLARED_SOURCES);
            data.writeStrongBinder(observer);
            boolean transacted = b.transact(TXN_DECLARE, data, reply, 0);
            reply.readException();
            ok = transacted && reply.readInt() != 0;
        } catch (Exception e) {
            UniLog.w(LogTags.MEDIA, "语音媒体桥：声明失败", e);
        } finally {
            data.recycle();
            reply.recycle();
        }
        declared = ok;
        if (ok) {
            UniLog.i(LogTags.MEDIA, "语音媒体桥：声明成功（语音搜索/点播将路由到桌面）");
        } else {
            UniLog.w(LogTags.MEDIA, "语音媒体桥：声明被拒绝（mediacenter 未打补丁或不支持）");
        }
    }

    private void cancel(IBinder b) {
        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
            data.writeInterfaceToken(DESC_SVC);
            data.writeStrongBinder(observer);
            b.transact(TXN_CANCEL, data, reply, 0);
            reply.readException();
        } catch (Exception ignored) {
        } finally {
            data.recycle();
            reply.recycle();
        }
    }

    private void registerCollect(IBinder service) {
        IBinder token = null;
        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
            data.writeInterfaceToken(DESC_SVC);
            data.writeString(REGISTER_NAME);
            data.writeStrongBinder(collectClient);
            boolean transacted = service.transact(TXN_REGISTER_IN_MUSIC, data, reply, 0);
            reply.readException();
            token = transacted ? reply.readStrongBinder() : null;
        } catch (Exception e) {
            UniLog.w(LogTags.MEDIA, "语音媒体桥：注册收藏客户端失败", e);
        } finally {
            data.recycle();
            reply.recycle();
        }
        if (token == null) {
            collectToken = null;
            collectDeclared = false;
            return;
        }
        collectToken = token;
        boolean ok = false;
        for (int i = 0; i < DECLARE_REPEAT; i++) {
            if (declareCollect(service, token)) ok = true;
        }
        collectDeclared = ok;
        UniLog.i(LogTags.MEDIA, "语音媒体桥：收藏客户端注册", "ok", ok);
    }

    private boolean declareCollect(IBinder service, IBinder token) {
        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
            data.writeInterfaceToken(DESC_SVC);
            data.writeStrongBinder(token);
            data.writeIntArray(new int[]{COLLECT_TYPE_MUSIC});
            boolean transacted = service.transact(TXN_DECLARE_COLLECT, data, reply, 0);
            reply.readException();
            return transacted && reply.readInt() != 0;
        } catch (Exception e) {
            UniLog.w(LogTags.MEDIA, "语音媒体桥：声明可收藏类型失败", e);
            return false;
        } finally {
            data.recycle();
            reply.recycle();
        }
    }

    private static Query readQuery(Parcel data, int code) {
        try {
            int operation = data.readInt();
            String rawText = nonNull(data.readString());
            String song = nonNull(data.readString());
            data.readString(); // weakmatch
            int sourceType = data.readInt();
            String artist = nonNull(data.readString());
            String album = nonNull(data.readString());
            data.readString(); // author
            data.readString(); // composer
            data.readString(); // description
            data.readString(); // subtitle
            data.readString(); // rating
            data.readString(); // year
            data.readInt(); // albumIndex
            String category = nonNull(data.readString());
            data.readString(); // subCategoryStr
            data.readInt(); // mediaType
            data.readString(); // mediaId
            data.readString(); // mediaCp
            data.readString(); // targetType
            data.readInt(); // qualityType
            int targetPlayType = data.readInt();
            data.readString(); // items
            return new Query(operation, rawText, song, artist, album, sourceType, targetPlayType, category);
        } catch (Exception e) {
            UniLog.w(LogTags.MEDIA, "语音媒体桥：解析 r.d 失败", e, "txn", code);
            return null;
        }
    }

    private static String nonNull(String s) {
        return s == null ? "" : s;
    }
}
