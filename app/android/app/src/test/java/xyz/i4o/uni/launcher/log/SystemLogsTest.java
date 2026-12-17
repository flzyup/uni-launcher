package xyz.i4o.uni.launcher.log;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;
import org.junit.Assume;

import java.io.ByteArrayInputStream;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.TimeoutException;

/**
 * 系统日志采集的两段纯逻辑：dropbox 过滤与限长读取。
 *
 * 诊断包里的系统证据只在出问题时才有用，过滤错一条就可能漏掉真正的 ANR，
 * 所以这里把「怎么算命中」和「最多读多少」都钉成测试。
 */
public class SystemLogsTest {
    private static final String HEADER = "Drop box contents: 1000 entries\nMax entries: 1000\n\n";

    @Test public void commandReportsStdoutStderrAndExitCode() throws Exception {
        Assume.assumeTrue(new File("/bin/sh").canExecute());
        SystemLogs.Result result = SystemLogs.exec(
                new String[]{"/bin/sh", "-c", "printf event; printf denied >&2; exit 1"},
                128, true, 4000);
        assertEquals("event", new String(result.captured.data, StandardCharsets.UTF_8));
        assertEquals("denied", result.error);
        assertEquals(1, result.exitCode);
    }

    @Test(expected = TimeoutException.class, timeout = 5000)
    public void unresponsiveCommandTimesOut() throws Exception {
        Assume.assumeTrue(new File("/bin/sh").canExecute());
        SystemLogs.exec(new String[]{"/bin/sh", "-c", "while :; do :; done"}, 128, false, 200);
    }

    @Test public void dropboxKeepsOnlyRelevantEntryTypes() {
        String raw = HEADER
                + "========================================\n"
                + "2026-12-16 17:56:14 system_app_crash (text, 970 bytes)\n"
                + "Process: com.ecarx.statemanager.service\n"
                + "java.lang.RuntimeException: boom\n"
                + "========================================\n"
                + "2026-12-16 18:02:01 system_app_strictmode (text, 300 bytes)\n"
                + "strictmode violation\n"
                + "========================================\n"
                + "2026-12-16 18:05:09 data_app_anr (text, 4200 bytes)\n"
                + "ANR in xyz.i4o.uni.launcher\n";

        String filtered = SystemLogs.filterDropboxForTest(raw);

        assertTrue(filtered.contains("system_app_crash"));
        assertTrue(filtered.contains("data_app_anr"));
        assertFalse("strictmode 不该混进 ANR 包", filtered.contains("system_app_strictmode"));
        assertFalse("表头不是条目", filtered.contains("Drop box contents"));
    }

    @Test public void dropboxWithoutAnyRelevantEntryStaysEmpty() {
        String raw = HEADER
                + "========================================\n"
                + "2026-12-16 18:02:01 system_app_strictmode (text, 300 bytes)\n"
                + "strictmode violation\n";

        assertEquals("", SystemLogs.filterDropboxForTest(raw));
    }

    @Test public void tailReadKeepsTheNewestBytesOnly() throws Exception {
        byte[] input = "old-evidence-NEWEST".getBytes(StandardCharsets.UTF_8);

        byte[] kept = SystemLogs.readForTest(new ByteArrayInputStream(input), 11, false);

        assertEquals("ence-NEWEST", new String(kept, StandardCharsets.UTF_8));
    }

    @Test public void tailReadStaysInsideTheLimitWhenOutputIsHuge() throws Exception {
        byte[] input = new byte[200_000];
        for (int i = 0; i < input.length; i++) input[i] = (byte) ('a' + i % 26);

        byte[] kept = SystemLogs.readForTest(new ByteArrayInputStream(input), 4096, false);

        assertEquals(4096, kept.length);
    }

    @Test public void headReadStopsAtTheLimit() throws Exception {
        byte[] input = "0123456789".getBytes(StandardCharsets.UTF_8);

        byte[] kept = SystemLogs.readForTest(new ByteArrayInputStream(input), 4, true);

        assertEquals("0123", new String(kept, StandardCharsets.UTF_8));
    }

    @Test public void logcatKeepsOnlyAnrOomLines() {
        String raw = "12-16 18:27:47.098  1869  4919 I am_proc_died: [0,19943,svc,0,9]\n"
                + "12-16 18:27:48.000  1869  4919 I sysui_action: [316,-1]\n"
                + "12-16 18:27:52.042  1869  3952 I am_crash: [19994,0,svc]\n";

        String filtered = SystemLogs.filterLogcatForTest(raw, "events", SystemLogs.EVENT_PATTERN_FOR_TEST, true);

        assertTrue(filtered.contains("am_proc_died"));
        assertTrue(filtered.contains("am_crash"));
        assertFalse("普通事件不该占包体", filtered.contains("sysui_action"));
    }

    @Test public void emptyLogcatSaysWhetherItLackedPermission() {
        String granted = SystemLogs.filterLogcatForTest("nothing here\n", "events",
                SystemLogs.EVENT_PATTERN_FOR_TEST, true);
        String denied = SystemLogs.filterLogcatForTest("nothing here\n", "events",
                SystemLogs.EVENT_PATTERN_FOR_TEST, false);

        assertTrue(granted.contains("没有匹配的 ANR / OOM 事件"));
        assertFalse("有权限时不该提权限", granted.contains("READ_LOGS"));
        assertTrue("没权限必须写清楚，不能装成系统很干净", denied.contains("READ_LOGS"));
    }
}
