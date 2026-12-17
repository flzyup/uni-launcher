package xyz.i4o.uni.launcher.integration;

import org.json.JSONArray;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * 5 门（左前、右前、左后、右后、尾门）只读信号映射：
 * 优先解析 Geely PA 属性 560993300..560993304（1=开, 2=关），
 * 缺失时对四扇侧门回退到 ICarFunction(553779968) 的 zone(1/4/16/64) 读数。
 */
final class OfficialBodySignals {
    private OfficialBodySignals() {}

    static void append(JSONObject fields, JSONObject probe, int driverZone) throws Exception {
        JSONArray entries = probe.optJSONArray("properties");
        JSONArray zones = probe.optJSONArray("zones");
        String[] names = {"doorFrontLeft", "doorFrontRight", "doorRearLeft", "doorRearRight", "tailgateOpen", "hoodOpen"};
        // 领克国内车型均为左舵；仅明确读到右舵 (driverZone == 4) 时翻转左右，
        // 避免开机早期 driverZone 未就绪时丢弃全部四扇侧门。
        boolean rightHandDrive = driverZone == 4;
        int[] indexes = rightHandDrive
                ? new int[]{2, 0, 3, 1, 4, -1}
                : new int[]{0, 2, 1, 3, 4, -1};
        int[] fallbackZones = rightHandDrive
                ? new int[]{4, 1, 64, 16, -1, -1}
                : new int[]{1, 4, 16, 64, -1, -1};
        int valid = 0, verified = 0;
        long observedAtMs = probe.optLong("observedAtMs", System.currentTimeMillis());
        for (int i = 0; i < names.length; i++) {
            JSONObject source = entries != null && indexes[i] >= 0 ? entries.optJSONObject(indexes[i]) : null;
            JSONObject field = new JSONObject().put("valid", false).put("verified", false)
                    .put("writable", false).put("source", "Geely PA 只读")
                    .put("reason", indexes[i] < 0 ? "机舱盖信号未确认" : "开关状态待实车验证")
                    .put("updatedAtMs", observedAtMs);
            if (source != null) {
                for (String key : new String[]{"propertyId", "raw", "active", "halStatus", "availabilityRaw", "formatRaw", "statusRaw", "sourceTimestampNanos"})
                    if (source.has(key) && !source.isNull(key)) field.put(key, source.get(key));
                if (source.has("reason")) field.put("reason", source.optString("reason"));
                // The observed IP753 enum is 1=open, 2=closed. 0 and unexpected
                // values remain unknown, never silently closed.
                Object raw = source.opt("raw");
                if (source.optBoolean("active", false) && source.optInt("halStatus", -1) == 0
                        && raw instanceof Number && (((Number) raw).intValue() == 1 || ((Number) raw).intValue() == 2)) {
                    boolean driverVerified = !rightHandDrive && indexes[i] == 0;
                    field.put("valid", true).put("value", ((Number) raw).intValue() == 1)
                            .put("verified", driverVerified)
                            .put("reason", driverVerified ? "主驾门实车已核对" : "PA 枚举映射(1=开,2=关)");
                }
            }
            if (!field.optBoolean("valid") && fallbackZones[i] > 0 && zones != null) {
                JSONObject zEntry = findZone(zones, fallbackZones[i]);
                Object zRaw = zEntry != null ? zEntry.opt("raw") : null;
                if (zRaw instanceof Number && (((Number) zRaw).intValue() == 1 || ((Number) zRaw).intValue() == 2)) {
                    field.put("valid", true)
                            .put("value", ((Number) zRaw).intValue() == 1)
                            .put("raw", ((Number) zRaw).intValue())
                            .put("source", "ICarFunction 只读")
                            .put("reason", "SDK 门控分区映射(zone=" + fallbackZones[i] + ")");
                }
            }
            fields.put(names[i], field);
            if (field.optBoolean("valid")) valid++;
            if (field.optBoolean("verified")) verified++;
        }
        // This mapper runs on every poll, so it only reports a logcat heartbeat;
        // the persisted raw values come from the body/probe anchor.
        UniLog.heartbeat(LogTags.SIGNAL, "body/map", "driverZone", driverZone,
                "valid", valid, "verified", verified);
    }

    private static JSONObject findZone(JSONArray zones, int targetZone) {
        for (int i = 0; i < zones.length(); i++) {
            JSONObject entry = zones.optJSONObject(i);
            if (entry != null && entry.optInt("zone", -1) == targetZone) return entry;
        }
        return null;
    }
}
