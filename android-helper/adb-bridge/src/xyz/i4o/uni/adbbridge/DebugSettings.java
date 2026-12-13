package xyz.i4o.uni.adbbridge;

/**
 * Merged from unified-adb: atomic enable & rollback of development_settings_enabled / adb_enabled.
 */
public final class DebugSettings {
    public static final String DEV = "development_settings_enabled";
    public static final String ADB = "adb_enabled";
    public static final int ENABLED = 1;
    public static final int NO_COMPONENT = -1;

    public interface Backend {
        String get(String key) throws Exception;
        boolean put(String key, String value) throws Exception;
        int componentState() throws Exception;
        void componentState(int state) throws Exception;
    }

    public interface Store {
        Snapshot load() throws Exception;
        void save(Snapshot snapshot) throws Exception;
        void clear() throws Exception;
    }

    public static final class Snapshot {
        public final String dev;
        public final String adb;
        public final int component;

        public Snapshot(String dev, String adb, int component) {
            this.dev = dev;
            this.adb = adb;
            this.component = component;
        }
    }

    private final Backend backend;
    private final Store store;

    public DebugSettings(Backend backend, Store store) {
        this.backend = backend;
        this.store = store;
    }

    public void enable() throws Exception {
        Snapshot before = store.load();
        if (before == null) {
            before = new Snapshot(backend.get(DEV), backend.get(ADB), backend.componentState());
            store.save(before);
        }
        try {
            requireWrite(DEV, "1");
            requireWrite(ADB, "1");
            if (before.component != NO_COMPONENT) backend.componentState(ENABLED);
            requireSame("1", backend.get(DEV));
            requireSame("1", backend.get(ADB));
            if (before.component != NO_COMPONENT && backend.componentState() != ENABLED) {
                throw new IllegalStateException("开发者页面未启用");
            }
        } catch (Exception error) {
            try {
                applySnapshot(before);
                store.clear();
            } catch (Exception rollbackError) {
                error.addSuppressed(rollbackError);
            }
            throw error;
        }
    }

    public boolean restore() throws Exception {
        Snapshot before = store.load();
        if (before == null) return false;
        applySnapshot(before);
        store.clear();
        return true;
    }

    private void applySnapshot(Snapshot before) throws Exception {
        Exception first = null;
        try { requireWrite(ADB, before.adb); } catch (Exception e) { first = e; }
        try { requireWrite(DEV, before.dev); } catch (Exception e) {
            if (first == null) first = e; else first.addSuppressed(e);
        }
        try { if (before.component != NO_COMPONENT) backend.componentState(before.component); } catch (Exception e) {
            if (first == null) first = e; else first.addSuppressed(e);
        }
        if (first != null) throw first;
        requireSame(before.adb, backend.get(ADB));
        requireSame(before.dev, backend.get(DEV));
        if (before.component != NO_COMPONENT && backend.componentState() != before.component) {
            throw new IllegalStateException("开发者页面状态恢复后不一致");
        }
    }

    private void requireWrite(String key, String value) throws Exception {
        if (!backend.put(key, value)) throw new IllegalStateException("无法写入 " + key);
    }

    private static void requireSame(String expected, String actual) {
        if (expected == null ? actual != null : !expected.equals(actual)) {
            throw new IllegalStateException("系统设置回读结果不一致");
        }
    }
}
