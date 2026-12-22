package xyz.i4o.uni.adbbridge;

/**
 * Merged from unified-adb: reversible switching of service.adb.tcp.port / persist.adb.tcp.port and adbd restart.
 */
public final class PortSwitch {
    public static final String SERVICE = "service.adb.tcp.port";
    public static final String PERSIST = "persist.adb.tcp.port";

    public interface Backend {
        String get(String key) throws Exception;
        void set(String key, String value) throws Exception;
        void restart() throws Exception;
    }

    public interface Store {
        Snapshot load() throws Exception;
        void save(Snapshot value) throws Exception;
        void clear() throws Exception;
    }

    public static final class Snapshot {
        public final String service;
        public final String persist;

        public Snapshot(String service, String persist) {
            this.service = service;
            this.persist = persist;
        }
    }

    private final Backend backend;
    private final Store store;

    public PortSwitch(Backend backend, Store store) {
        this.backend = backend;
        this.store = store;
    }

    public void enable() throws Exception {
        Snapshot original = store.load();
        if (original == null) {
            original = new Snapshot(backend.get(SERVICE), backend.get(PERSIST));
            store.save(original);
        }
        try {
            try {
                backend.set(SERVICE, "5555");
            } catch (Exception denied) {
                if (!backend.get(SERVICE).equals(original.service) || original.service.length() != 0) {
                    throw denied;
                }
                try {
                    backend.set(PERSIST, "5555");
                } catch (Exception fallback) {
                    fallback.addSuppressed(denied);
                    throw fallback;
                }
            }
            try {
                backend.set(PERSIST, "5555");
            } catch (Exception ignored) {
                // persist 写失败时仍以 service 端口为准，下次开机再靠桥拉起。
            }
            String effective = backend.get(SERVICE);
            if (effective.length() == 0) effective = backend.get(PERSIST);
            if (!"5555".equals(effective)) throw new IllegalStateException("端口回读不一致");
            backend.restart();
        } catch (Exception failure) {
            try {
                restoreValues(original, false);
                store.clear();
            } catch (Exception rollback) {
                failure.addSuppressed(rollback);
            }
            throw failure;
        }
    }

    public boolean restore() throws Exception {
        Snapshot original = store.load();
        if (original == null) return false;
        restoreValues(original, true);
        store.clear();
        return true;
    }

    private void restoreValues(Snapshot original, boolean forceRestart) throws Exception {
        boolean changed = false;
        Exception first = null;
        try {
            if (!original.service.equals(backend.get(SERVICE))) {
                backend.set(SERVICE, original.service);
                changed = true;
            }
        } catch (Exception error) {
            first = error;
        }
        try {
            if (!original.persist.equals(backend.get(PERSIST))) {
                backend.set(PERSIST, original.persist);
                changed = true;
            }
        } catch (Exception error) {
            if (first == null) first = error; else first.addSuppressed(error);
        }
        if (first != null) throw first;
        if (!original.service.equals(backend.get(SERVICE))
                || !original.persist.equals(backend.get(PERSIST))) {
            throw new IllegalStateException("端口恢复回读不一致");
        }
        if (changed || forceRestart) backend.restart();
    }
}
