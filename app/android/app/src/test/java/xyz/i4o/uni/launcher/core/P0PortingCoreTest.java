package xyz.i4o.uni.launcher.core;

import static org.junit.Assert.*;

import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import org.junit.Test;
import xyz.i4o.uni.launcher.integration.HotspotController;

public final class P0PortingCoreTest {

    // ---------------------------------------------------------------- 1. 日夜联动
    @Test
    public void dayNightPolicyResolvesAllFourStrategies() {
        assertEquals(Boolean.FALSE, DayNightPolicy.nightFromDisplay(1));
        assertEquals(Boolean.TRUE, DayNightPolicy.nightFromDisplay(2));
        assertNull(DayNightPolicy.nightFromDisplay(0));

        assertEquals(Boolean.FALSE, DayNightPolicy.nightFromAmapState(37));
        assertEquals(Boolean.TRUE, DayNightPolicy.nightFromAmapState(38));
        assertNull(DayNightPolicy.nightFromAmapState(8));

        // sensor 策略：有光感取光感，无光感回落系统
        DayNightPolicy.Decision s1 = DayNightPolicy.resolve("sensor", 600, 390, 1110, Boolean.FALSE, Boolean.TRUE, false);
        assertTrue(s1.night);
        assertEquals("sensor", s1.activeSource);

        DayNightPolicy.Decision s2 = DayNightPolicy.resolve("sensor", 600, 390, 1110, Boolean.TRUE, null, false);
        assertFalse(s2.night);
        assertEquals("system", s2.activeSource);

        // amap 策略：优先高德，回落光感，再回落系统
        DayNightPolicy.Decision a1 = DayNightPolicy.resolve("amap", 600, 390, 1110, Boolean.TRUE, Boolean.FALSE, false);
        assertTrue(a1.night);
        assertEquals("amap", a1.activeSource);

        // schedule 策略：06:30..18:30 白天，其余夜间
        assertFalse(DayNightPolicy.isNightBySchedule(12 * 60, 390, 1110));
        assertTrue(DayNightPolicy.isNightBySchedule(20 * 60, 390, 1110));
        assertTrue(DayNightPolicy.isNightBySchedule(5 * 60, 390, 1110));
    }

    // ---------------------------------------------------------------- 2. Home 双击最近任务
    @Test
    public void homeKeyPolicyDoubleTapAndTripleTap() {
        HomeKeyPolicy.Detector d = new HomeKeyPolicy.Detector(350L);
        assertEquals(HomeKeyPolicy.Action.GO_HOME, d.onPress(1000L, true, true));
        assertTrue(d.pending());
        // 窗口内第二次 → 最近任务并清零
        assertEquals(HomeKeyPolicy.Action.SHOW_RECENTS, d.onPress(1250L, true, true));
        assertFalse(d.pending());
        // 连按第三下 → 回桌面，不会变成第二次双击
        assertEquals(HomeKeyPolicy.Action.GO_HOME, d.onPress(1350L, true, true));
        // 超过窗口 → 回桌面
        assertEquals(HomeKeyPolicy.Action.GO_HOME, d.onPress(2000L, true, true));
        // 关闭双击映射 → 始终回桌面
        assertEquals(HomeKeyPolicy.Action.GO_HOME, d.onPress(2100L, true, false));
        // 关闭总开关 → NONE
        assertEquals(HomeKeyPolicy.Action.NONE, d.onPress(2200L, false, true));
    }

    // ---------------------------------------------------------------- 3. 按键增强协议与手势
    @Test
    public void oemKeyProtocolAndGestureSynthesis() {
        OemKeyProtocol.OemKeyEvent ev = OemKeyProtocol.parse(
                OemKeyProtocol.ACTION_VOICE, OemKeyProtocol.KEY_R_VOICE_ASSIST, OemKeyProtocol.ACTION_TYPE_CLICK);
        assertNotNull(ev);
        assertTrue(OemKeyProtocol.isVoiceKey(ev.keyCode));
        assertFalse(OemKeyProtocol.isVoiceKey(OemKeyProtocol.KEY_MEDIA_NEXT));
        assertTrue(OemKeyProtocol.isMediaNext(OemKeyProtocol.KEY_R_MEDIA_NEXT));

        OemKeyGesture g = new OemKeyGesture(350L);
        // 未配双击动作：单击零延迟立刻触发
        assertEquals(OemKeyGesture.Outcome.FIRE_CLICK,
                g.onEvent(OemKeyProtocol.Press.CLICK, 100L, false));
        // 已配双击动作：第一次等待，350ms 内第二次合成 DOUBLE
        assertEquals(OemKeyGesture.Outcome.WAIT_DOUBLE,
                g.onEvent(OemKeyProtocol.Press.CLICK, 200L, true));
        assertEquals(OemKeyGesture.Outcome.FIRE_DOUBLE,
                g.onEvent(OemKeyProtocol.Press.CLICK, 450L, true));
        // 超时结算单击
        assertEquals(OemKeyGesture.Outcome.WAIT_DOUBLE,
                g.onEvent(OemKeyProtocol.Press.CLICK, 1000L, true));
        assertFalse(g.onDoubleTimeout(1200L));
        assertTrue(g.onDoubleTimeout(1400L));
        // 长按直接触发并清待定
        assertEquals(OemKeyGesture.Outcome.FIRE_LONG,
                g.onEvent(OemKeyProtocol.Press.LONG, 2000L, true));
        assertTrue(KeyActionPolicy.validAction(KeyActionPolicy.ACTION_CLOSE_WINDOWS));
    }

    // ---------------------------------------------------------------- 4. 自动热点纯逻辑
    @Test
    public void hotspotCooldownAndAutoStartPolicy() {
        assertTrue(HotspotController.isActiveState(HotspotController.STATE_ENABLED));
        assertFalse(HotspotController.isActiveState(HotspotController.STATE_DISABLED));
        assertTrue(HotspotController.shouldAutoStart(true, false, 0L, 1000L));
        assertFalse(HotspotController.shouldAutoStart(true, true, 0L, 1000L));
        assertFalse(HotspotController.shouldAutoStart(true, false, 1000L, 1000L + 60_000L));
        assertTrue(HotspotController.shouldAutoStart(
                true, false, 1000L, 1000L + HotspotController.AUTO_COOLDOWN_MS));
    }

    // ---------------------------------------------------------------- 5. 智能自动任务引擎
    @Test
    public void automationEngineEdgeCooldownAndIgnitionDirection() {
        AutomationEngine engine = new AutomationEngine();
        AutomationRule coldSeat = new AutomationRule(
                "r1", "低温加热", true, AutomationRule.COND_TEMP_LT, 10.0,
                AutomationRule.ACTION_SEAT_HEAT_DRIVER, "2", 0, 60);
        AutomationRule lockWin = new AutomationRule(
                "r2", "熄火关窗", true, AutomationRule.COND_IGNITION_OFF, 0,
                AutomationRule.ACTION_CLOSE_WINDOWS, "", 0, 10);
        List<AutomationRule> rules = Arrays.asList(coldSeat, lockWin);

        // 传感器为空：不误触
        assertTrue(engine.evaluate(rules, new AutomationEngine.Snapshot(null, null, null, null, null, null), 1000L).isEmpty());
        // 温度首次 <= 10：边沿触发 r1；点火从未知到通电（向上）：不触 r2
        List<AutomationRule> f1 = engine.evaluate(rules,
                new AutomationEngine.Snapshot(8.0, 40, 20, 0, false, AutomationEngine.IGNITION_ACTIVE), 2000L);
        assertEquals(1, f1.size());
        assertEquals("r1", f1.get(0).id);

        // 持续低温：不再重复触发
        assertTrue(engine.evaluate(rules,
                new AutomationEngine.Snapshot(7.0, 40, 20, 0, false, AutomationEngine.IGNITION_DRIVING), 3000L).isEmpty());

        // 温度回升再降，仍在 60s 冷却期内：不触发
        engine.evaluate(rules,
                new AutomationEngine.Snapshot(15.0, 40, 20, 0, false, AutomationEngine.IGNITION_DRIVING), 4000L);
        assertTrue(engine.evaluate(rules,
                new AutomationEngine.Snapshot(9.0, 40, 20, 0, false, AutomationEngine.IGNITION_DRIVING), 10_000L).isEmpty());

        // 车辆由行驶掉电到熄火：触发 r2
        List<AutomationRule> f2 = engine.evaluate(rules,
                new AutomationEngine.Snapshot(9.0, 40, 20, 0, false, AutomationEngine.IGNITION_INACTIVE), 15_000L);
        assertEquals(1, f2.size());
        assertEquals("r2", f2.get(0).id);

        // 从离车上电（向上方向）：绝不触发熄火规则
        engine.evaluate(rules,
                new AutomationEngine.Snapshot(15.0, 40, 20, 0, false, AutomationEngine.IGNITION_ABANDON), 30_000L);
        assertTrue(engine.evaluate(rules,
                new AutomationEngine.Snapshot(15.0, 40, 20, 0, false, AutomationEngine.IGNITION_CONVENIENCE), 45_000L).isEmpty());
    }

    // ---------------------------------------------------------------- 6. 嵌入地图黑屏分级自愈
    @Test
    public void navBlackHealStagedEscalationAndFrameReset() {
        NavBlackHealPolicy p = new NavBlackHealPolicy();
        p.onActivated(1000L, true);

        // 冷启动跳板保护窗内拦回一次即消费
        assertTrue(p.shouldInterceptColdStartHijack(2000L));
        assertFalse(p.shouldInterceptColdStartHijack(2100L));
        assertEquals(1, p.hijackInterceptCount());

        // 未到超时前不自愈
        assertEquals(NavBlackHealPolicy.Action.NONE, p.evaluate(5000L, true, false, false).action);
        // 超时 → 一级 RELAUNCH
        assertEquals(NavBlackHealPolicy.Action.RELAUNCH, p.evaluate(14_000L, true, false, false).action);
        assertEquals(NavBlackHealPolicy.STAGE_RELAUNCH, p.stage());
        // 冷却期内不升级
        assertEquals(NavBlackHealPolicy.Action.NONE, p.evaluate(25_000L, true, false, true).action);
        // 过 20s 冷却 → 二级 REBUILD
        assertEquals(NavBlackHealPolicy.Action.REBUILD, p.evaluate(35_000L, true, false, true).action);
        assertEquals(NavBlackHealPolicy.STAGE_REBUILD, p.stage());
        // 已达上限 → 放弃
        assertEquals(NavBlackHealPolicy.Action.NONE, p.evaluate(99_000L, true, false, true).action);
        // 新帧到达 → 复位到 Stage 0
        p.onFrameArrived(100_000L);
        assertEquals(NavBlackHealPolicy.STAGE_NONE, p.stage());
    }

    @Test
    public void navFocusAndHijackUseStrictWhitelist() {
        assertTrue(NavBlackHealPolicy.matchesEmbeddedMapPackage(
                "com.autonavi.amapauto", "com.autonavi.amapauto"));
        assertFalse(NavBlackHealPolicy.matchesEmbeddedMapPackage(
                "com.ecarx.settings", "com.autonavi.amapauto"));
        assertFalse(NavBlackHealPolicy.matchesEmbeddedMapPackage(
                "xyz.i4o.uni.launcher", "com.autonavi.amapauto"));
        assertFalse(NavBlackHealPolicy.matchesEmbeddedMapPackage(null, "com.autonavi.amapauto"));
        assertFalse(NavBlackHealPolicy.matchesEmbeddedMapPackage("", ""));

        // 仅当全局焦点明确等于我们自己的 VirtualDisplay ID 时才允许回收
        assertTrue(NavBlackHealPolicy.shouldReclaimVirtualDisplayFocus(12, 12, 0));
        assertFalse(NavBlackHealPolicy.shouldReclaimVirtualDisplayFocus(0, 12, 0));
        assertFalse(NavBlackHealPolicy.shouldReclaimVirtualDisplayFocus(1, 12, 0));
        assertFalse(NavBlackHealPolicy.shouldReclaimVirtualDisplayFocus(-1, 12, 0));
        assertFalse(NavBlackHealPolicy.shouldReclaimVirtualDisplayFocus(0, 0, 0));
        assertFalse(NavBlackHealPolicy.shouldReclaimVirtualDisplayFocus(-1, -1, 0));
    }
}
