package xyz.i4o.uni.launcher.integration;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.SystemClock;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.core.AutomationEngine;
import xyz.i4o.uni.launcher.core.AutomationRule;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * 智能自动任务管理器：持久化规则、按遥测与日夜变化评估条件、延迟调度并派发车控/系统动作。
 */
public final class AutomationManager {
    public interface Executor {
        void execute(AutomationRule rule, String trigger);
    }

    public static final int MAX_RULES = 24;
    private static final String KEY_ENABLED = "automationEnabled";
    private static final String KEY_RULES = "automationRules";

    private final SharedPreferences prefs;
    private final Handler main;
    private final Runnable onChanged;
    private final AutomationEngine engine = new AutomationEngine();
    private final List<AutomationRule> rules = new ArrayList<>();
    private boolean bootFired;
    private volatile String lastTriggeredSummary = "";
    private volatile int firedCount;

    public AutomationManager(SharedPreferences prefs, Handler main, Runnable onChanged) {
        this.prefs = prefs;
        this.main = main;
        this.onChanged = onChanged;
        load();
    }

    public synchronized boolean enabled() {
        return prefs.getBoolean(KEY_ENABLED, true);
    }

    public synchronized void setEnabled(boolean on) {
        prefs.edit().putBoolean(KEY_ENABLED, on).apply();
        if (!on) engine.reset();
        notifyChanged();
    }

    public synchronized boolean addOrUpdate(AutomationRule rule) {
        if (rule == null || !rule.isValid()) return false;
        for (int i = 0; i < rules.size(); i++) {
            if (rules.get(i).id.equals(rule.id)) {
                rules.set(i, rule);
                persist();
                notifyChanged();
                return true;
            }
        }
        if (rules.size() >= MAX_RULES) return false;
        rules.add(rule);
        persist();
        notifyChanged();
        return true;
    }

    public synchronized boolean toggleRule(String id, boolean enabled) {
        for (int i = 0; i < rules.size(); i++) {
            AutomationRule r = rules.get(i);
            if (r.id.equals(id)) {
                rules.set(i, r.withEnabled(enabled));
                persist();
                notifyChanged();
                return true;
            }
        }
        return false;
    }

    public synchronized boolean removeRule(String id) {
        for (int i = 0; i < rules.size(); i++) {
            if (rules.get(i).id.equals(id)) {
                rules.remove(i);
                persist();
                notifyChanged();
                return true;
            }
        }
        return false;
    }

    public synchronized AutomationRule find(String id) {
        if (id == null) return null;
        for (AutomationRule r : rules) {
            if (r.id.equals(id)) return r;
        }
        return null;
    }

    /** 开机或首次进入桌面触发一次启动类规则。 */
    public synchronized void triggerStartup(String condition, Executor executor) {
        if (!enabled() || executor == null) return;
        if (AutomationRule.COND_BOOT.equals(condition)) {
            if (bootFired) return;
            bootFired = true;
        }
        for (AutomationRule rule : new ArrayList<>(rules)) {
            if (rule.enabled && condition.equals(rule.condition)) {
                scheduleExecution(rule, condition, executor);
            }
        }
    }

    /** 每次遥测/天气/日夜刷新时评估条件规则。 */
    public void tick(AutomationEngine.Snapshot snapshot, Executor executor) {
        if (!enabled() || snapshot == null || executor == null) return;
        List<AutomationRule> copy;
        synchronized (this) {
            if (rules.isEmpty()) return;
            copy = new ArrayList<>(rules);
        }
        List<AutomationRule> fired = engine.evaluate(copy, snapshot, SystemClock.elapsedRealtime());
        for (AutomationRule rule : fired) {
            scheduleExecution(rule, "condition:" + rule.condition, executor);
        }
    }

    public boolean runNow(String id, Executor executor) {
        AutomationRule rule = find(id);
        if (rule == null || executor == null) return false;
        dispatch(rule, "manual", executor);
        return true;
    }

    public synchronized JSONObject snapshot() {
        JSONObject out = new JSONObject();
        try {
            JSONArray list = new JSONArray();
            for (AutomationRule r : rules) list.put(r.toJson());
            out.put("enabled", enabled())
                .put("rules", list)
                .put("firedCount", firedCount)
                .put("lastTriggered", lastTriggeredSummary);
        } catch (Exception ignored) {}
        return out;
    }

    private void scheduleExecution(AutomationRule rule, String trigger, Executor executor) {
        long delayMs = rule.delaySeconds * 1000L;
        if (delayMs <= 0) {
            dispatch(rule, trigger, executor);
        } else {
            main.postDelayed(() -> dispatch(rule, trigger + "+delay" + rule.delaySeconds + "s", executor), delayMs);
        }
    }

    private void dispatch(AutomationRule rule, String trigger, Executor executor) {
        firedCount++;
        lastTriggeredSummary = (rule.name.isEmpty() ? rule.id : rule.name) + " · " + trigger;
        UniLog.event(LogTags.APP, "自动任务触发",
                "id", rule.id, "condition", rule.condition, "action", rule.action,
                "target", rule.target, "trigger", trigger);
        try {
            executor.execute(rule, trigger);
        } catch (Throwable e) {
            UniLog.w(LogTags.APP, "自动任务执行异常", e, "id", rule.id);
        }
        notifyChanged();
    }

    private synchronized void load() {
        rules.clear();
        String raw = prefs.getString(KEY_RULES, "");
        if (raw == null || raw.isEmpty()) {
            // 预置 3 条典型场景模板（默认关闭，绝不越权自动写入车控）
            rules.add(new AutomationRule(
                    "tpl-winter-seat", "低温自动开启主驾座椅加热", false,
                    AutomationRule.COND_TEMP_LT, 10, AutomationRule.ACTION_SEAT_HEAT_DRIVER, "2", 2, 600));
            rules.add(new AutomationRule(
                    "tpl-aqi-recirc", "车内 AQI 偏高切换内循环", false,
                    AutomationRule.COND_AQI_GT, 100, AutomationRule.ACTION_CIRC_INNER, "", 0, 300));
            rules.add(new AutomationRule(
                    "tpl-lock-windows", "离车锁车一键关窗", false,
                    AutomationRule.COND_LOCK_CAR, 0, AutomationRule.ACTION_CLOSE_WINDOWS, "", 1, 60));
            return;
        }
        try {
            JSONArray arr = new JSONArray(raw);
            for (int i = 0; i < arr.length() && rules.size() < MAX_RULES; i++) {
                AutomationRule parsed = AutomationRule.fromJson(arr.optJSONObject(i));
                if (parsed != null) rules.add(parsed);
            }
        } catch (Exception ignored) {}
    }

    private synchronized void persist() {
        JSONArray arr = new JSONArray();
        for (AutomationRule r : rules) arr.put(r.toJson());
        prefs.edit().putString(KEY_RULES, arr.toString()).apply();
    }

    private void notifyChanged() {
        if (onChanged != null) main.post(onChanged);
    }
}
