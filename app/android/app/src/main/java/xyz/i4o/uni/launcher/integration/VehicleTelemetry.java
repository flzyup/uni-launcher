package xyz.i4o.uni.launcher.integration;

import android.content.Context;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.core.VehicleIdentity;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/** Lifecycle owner for one vehicle channel.
 * {@link #start()} routes once, ONE_OS then ECARX then UNKNOWN, and opens only
 * that channel. The ECARX handle is the same {@code ICar} the router created.
 * Flutter only receives immutable cached snapshots.
 */
public final class VehicleTelemetry implements VehicleAdapter {
    /** Published when routing finds neither OneOS nor ECARX. */
    static final String CHANNEL_UNAVAILABLE = "车辆 OS 通道不可用";
    static final String PAUSED = "车辆数据读取已暂停";

    private final Context context;
    private final Runnable changed;
    private final CarOSRouter router;
    private volatile OfficialCarReader reader;
    private volatile OneOsReader oneOs;
    private volatile CarOSRouter.Selection selection;
    private volatile boolean routed;
    private volatile VehicleIdentity.Info fallbackIdentity;

    public VehicleTelemetry(Context context, Runnable changed) {
        this.context = context.getApplicationContext();
        this.changed = changed;
        this.router = new CarOSRouter(CarOSRouter.androidProbe(this.context));
    }

    /** Reason for a snapshot that has no open channel. */
    static String unavailableReason(CarOSRouter.Selection selection) {
        if (selection != null && selection.platform() == CarOSRouter.Platform.UNKNOWN) return CHANNEL_UNAVAILABLE;
        return PAUSED;
    }

    public synchronized void start() {
        if (reader != null || oneOs != null) return;
        if (routed && selection != null && selection.platform() == CarOSRouter.Platform.UNKNOWN) return;
        selection = router.select();
        routed = true;
        if (selection.platform() == CarOSRouter.Platform.ONE_OS) {
            UniLog.i(LogTags.VEHICLE, "车辆遥测启动", "source", "oneos", "channel", selection.describe());
            oneOs = new OneOsReader(selection.handle(), changed);
            oneOs.start();
            return;
        }
        if (selection.platform() == CarOSRouter.Platform.ECARX) {
            UniLog.i(LogTags.VEHICLE, "车辆遥测启动", "source", "ecarx", "channel", selection.describe());
            OfficialCarReader created = new OfficialCarReader(context, changed);
            created.adoptSdkCar(selection.handle());
            reader = created;
            created.start();
            return;
        }
        UniLog.i(LogTags.VEHICLE, CHANNEL_UNAVAILABLE, "oneOs", selection.oneOsReason(), "ecarx", selection.ecarxReason());
    }

    public JSONObject snapshot() {
        OneOsReader os = oneOs;
        if (os != null) return os.snapshot();
        OfficialCarReader current = reader;
        if (current != null) return current.snapshot();
        JSONObject result = new JSONObject();
        try {
            result.put("connected", false).put("writable", false)
                    .put("reason", unavailableReason(routed ? selection : null))
                    .put("fields", new JSONObject())
                    .put("climate", new JSONObject()).put("seatCapabilities", new JSONObject());
            CarOSRouter.Selection chosen = selection;
            if (chosen != null) {
                result.put("platform", chosen.platform().name());
                if (!chosen.oneOsReason().isEmpty()) result.put("oneOsReason", chosen.oneOsReason());
                if (!chosen.ecarxReason().isEmpty()) result.put("ecarxReason", chosen.ecarxReason());
            }
            VehicleIdentity.Info id = fallbackIdentity;
            if (id == null) fallbackIdentity = id = VehicleIdentityReader.read(context, null, null);
            if (!id.brand.isEmpty()) result.put("brand", id.brand);
            if (!id.model.isEmpty()) result.put("model", id.model);
            if (!id.vehicleType.isEmpty()) result.put("vehicleType", id.vehicleType);
            if (!id.projectCode.isEmpty()) result.put("projectCode", id.projectCode);
            if (!id.displayName.isEmpty()) result.put("displayName", id.displayName);
        } catch (Exception ignored) {}
        return result;
    }

    public boolean command(String action, String zone, String mode) {
        OneOsReader os = oneOs;
        if (os != null) {
            boolean accepted = os.command(action, zone, mode);
            UniLog.event(LogTags.VEHICLE, "用户下发车辆命令", "action", action, "zone", zone, "mode", mode,
                    "accepted", accepted, "channel", "ONE_OS");
            return accepted;
        }
        OfficialCarReader current = reader;
        boolean accepted = current != null && current.command(action, zone, mode);
        UniLog.event(LogTags.VEHICLE, "用户下发车辆命令", "action", action, "zone", zone, "mode", mode, "accepted", accepted);
        return accepted;
    }

    /** -1 while disconnected or on the read-only OneOS channel; otherwise the official PAC camera gate value. */
    public int cameraCapability() {
        if (oneOs != null) return -1;
        OfficialCarReader current = reader;
        return current == null ? -1 : current.cameraCapability();
    }

    public synchronized void stop() {
        OfficialCarReader old = reader;
        OneOsReader oldOs = oneOs;
        reader = null;
        oneOs = null;
        if (old != null) old.close();
        if (oldOs != null) oldOs.close();
        UniLog.i(LogTags.VEHICLE, "车辆遥测停止", "hadReader", old != null, "hadOneOs", oldOs != null);
    }

    public void close() { stop(); }
}
