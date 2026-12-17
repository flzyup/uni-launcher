package xyz.i4o.uni.launcher.log;

import android.content.Context;
import android.os.Build;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.regex.Pattern;

/**
 * 诊断包里的系统侧日志：ANR、OOM、dropbox 与 logcat 的关键事件。
 *
 * <p>应用自己的日志只能说明「UNI 做了什么」。卡死、被系统杀掉、低内存回收
 * 这些证据在系统侧，必须一起带回来，否则诊断包只能看到结果看不到原因。
 *
 * <h3>Android 9 的现实约束</h3>
 * <ul>
 *   <li>{@code /data/anr} 目录通常能列出，但具体 trace 文件普通应用读不到；</li>
 *   <li>{@code dumpsys activity lastanr} / {@code dumpsys dropbox} 需要 DUMP，
 *       UNI 在车机上已声明并获得；</li>
 *   <li>logcat 的 events / system 缓冲区可以直接读，但必须限量。</li>
 * </ul>
 * 任何一个来源失败都只记录原因，绝不能让诊断包导出失败。
 */
final class SystemLogs {
    /** 各来源的配额之和为 1.5 MiB，ANR trace 再多也有空间收 OOM 和 logcat。 */
    static final long MAX_TOTAL_BYTES = 1536L * 1024;
    static final int MAX_ANR_FILES = 3;
    private static final long MAX_ANR_FILE_BYTES = 128L * 1024;
    private static final long MAX_ACTIVITY_DUMP_BYTES = 256L * 1024;
    private static final long MAX_DROPBOX_BYTES = 384L * 1024;
    private static final long MAX_LOGCAT_BYTES = 128L * 1024;
    private static final long MAX_LOGCAT_READ = 1024L * 1024;
    private static final long COMMAND_TIMEOUT_MS = 4_000L;
    /** 目录名（诊断包里的 system/）。 */
    static final String DIR_NAME = "system";
    /**
     * dropbox 一次最多保留多少尾部内容。
     *
     * <p>这里只留最近 1 MB。系统 dropbox 在车机上可能有 1000 条、数 MB，
     * 全读进来再筛既慢又占内存，而诊断真正需要的是最近几次 ANR / OOM。
     */
    private static final long MAX_DROPBOX_READ = 1024L * 1024;

    private static final Pattern DROPBOX_SEPARATOR = Pattern.compile("^=+$", Pattern.MULTILINE);
    /** dropbox 条目头：{@code 2026-12-16 17:56:14 system_app_crash (text, ...)}。 */
    private static final Pattern DROPBOX_HEADER = Pattern.compile(
            "^\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2}\\s+(\\S+)", Pattern.MULTILINE);
    /** 只收与卡死、低内存、崩溃相关的 dropbox 类型。 */
    private static final Pattern DROPBOX_RELEVANT = Pattern.compile(
            "(?i)(anr|crash|watchdog|tombstone|lowmem|oom|lmk)");
    /** dropbox 最多收多少个最近条目（单条可能几十 KB）。 */
    private static final int MAX_DROPBOX_ENTRIES = 24;
    private static final Pattern EVENT_LINE = Pattern.compile(
            "\\b(am_anr|am_crash|am_kill|am_proc_died|am_low_memory|am_meminfo|lowmemorykiller|lowmem)\\b",
            Pattern.CASE_INSENSITIVE);
    private static final Pattern SYSTEM_LINE = Pattern.compile(
            "\\b(anr|oom|lowmem|lowmemorykiller|lmkd|watchdog|am_kill|fatal exception)\\b",
            Pattern.CASE_INSENSITIVE);

    /** 测试入口：events 缓冲区的匹配规则。 */
    static final Pattern EVENT_PATTERN_FOR_TEST = EVENT_LINE;

    private SystemLogs() {}

    /** 一次采集的产物。目录里是已经裁剪过的文件，导出完必须 cleanup。 */
    static final class Report {
        final File dir;
        final List<String> notes = new ArrayList<>();
        int fileCount;
        long bytes;

        Report(File dir) {
            this.dir = dir;
        }

        List<File> files() {
            List<File> files = new ArrayList<>();
            collectFiles(dir, files);
            files.sort((a, b) -> relative(a).compareTo(relative(b)));
            return files;
        }

        /** 诊断包里的相对路径（system/ 之后的部分）。 */
        String relative(File file) {
            String base = dir.getAbsolutePath();
            String path = file.getAbsolutePath();
            return path.startsWith(base) ? path.substring(base.length() + 1) : file.getName();
        }

        void cleanup() {
            deleteTree(dir);
            try {
                dir.delete();
            } catch (Throwable ignored) {
                // 同上
            }
        }
    }

    private static void collectFiles(File file, List<File> out) {
        if (file == null) return;
        if (file.isDirectory()) {
            File[] children = file.listFiles();
            if (children != null) {
                for (File child : children) collectFiles(child, out);
            }
            return;
        }
        out.add(file);
    }

    private static void deleteTree(File file) {
        if (file == null) return;
        if (file.isDirectory()) {
            File[] children = file.listFiles();
            if (children != null) {
                for (File child : children) deleteTree(child);
            }
        }
        try {
            file.delete();
        } catch (Throwable ignored) {
            // 临时目录清不掉就留给系统缓存清理
        }
    }

    /**
     * 采集系统侧日志。必须在后台线程调用。
     *
     * <p>每条来源都会写一行说明到 {@link Report#notes}，summary 直接引用，
     * 用户能看出「哪个来源没读到、为什么」。
     */
    static Report collect(Context context) {
        File dir = new File(context.getCacheDir(), "system-logs-" + UUID.randomUUID());
        Report report = new Report(dir);
        try {
            if (!dir.exists() && !dir.mkdirs()) {
                report.notes.add("系统日志临时目录创建失败: " + dir.getAbsolutePath());
                return report;
            }
            collectAnrFiles(report);
            collectCommand(report, "dumpsys-activity-lastanr.txt",
                    new String[]{"dumpsys", "activity", "lastanr"}, "dumpsys activity lastanr");
            collectCommand(report, "dumpsys-activity-oom.txt",
                    new String[]{"dumpsys", "activity", "oom"}, "dumpsys activity oom");
            collectDropbox(report);
            boolean canReadAllLogs = canReadAllLogs(context);
            if (!canReadAllLogs) {
                report.notes.add("logcat: 未持有 android.permission.READ_LOGS，"
                        + "系统只会返回本应用的日志，其它进程的 ANR/OOM 事件读不到");
            }
            collectLogcat(report, "logcat-events.txt", "events", EVENT_LINE,
                    "logcat -b events", canReadAllLogs);
            collectLogcat(report, "logcat-system.txt", "system", SYSTEM_LINE,
                    "logcat -b system", canReadAllLogs);
        } catch (Throwable t) {
            report.notes.add("系统日志采集异常: " + describe(t));
            UniLog.w(LogTags.LOG, "系统日志采集异常", t);
        }
        return report;
    }

    private static void collectAnrFiles(Report report) {
        File anrDir = new File("/data/anr");
        File[] listed;
        try {
            listed = anrDir.listFiles((dir, name) -> name.startsWith("anr_") || name.startsWith("trace_"));
        } catch (Throwable t) {
            report.notes.add("ANR 目录不可读: " + describe(t));
            return;
        }
        if (listed == null) {
            report.notes.add("ANR 目录不可列出（权限不足或路径不存在）: " + anrDir.getAbsolutePath());
            return;
        }
        List<File> files = new ArrayList<>(Arrays.asList(listed));
        files.sort((a, b) -> Long.compare(b.lastModified(), a.lastModified()));
        int copied = 0;
        int failed = 0;
        for (File file : files) {
            if (copied >= MAX_ANR_FILES) break;
            try (InputStream in = new FileInputStream(file)) {
                Captured captured = read(in, MAX_ANR_FILE_BYTES, true);
                if (save(report, "anr/" + file.getName(), captured.data, captured.truncated,
                        "ANR 文件 " + file.getName())) copied++;
            } catch (Throwable t) {
                failed++;
                if (failed <= 2) {
                    report.notes.add("ANR 文件 " + file.getName() + " 读取失败: " + describe(t));
                }
            }
        }
        if (copied == 0) {
            report.notes.add("ANR 目录有 " + files.size() + " 个候选文件，但一个都没能读取");
        } else {
            report.notes.add("ANR 文件: 读取 " + copied + " 份" + (failed > 0 ? "，失败 " + failed + " 份" : ""));
        }
    }

    private static void collectCommand(Report report, String name, String[] command, String label) {
        try {
            Captured captured = commandOutput(command, MAX_ACTIVITY_DUMP_BYTES, true);
            if (captured.data.length == 0) {
                report.notes.add(label + ": 无输出");
                return;
            }
            save(report, name, captured.data, captured.truncated, label);
        } catch (Throwable t) {
            report.notes.add(label + " 失败: " + describe(t));
        }
    }

    private static void collectDropbox(Report report) {
        String label = "dumpsys dropbox";
        try {
            // 只留尾部足够容纳最近几十条；dropbox 可以有 1000 条、几 MB，
            // 全读进来再筛会白白占掉车机内存。
            Captured captured = commandOutput(new String[]{"dumpsys", "dropbox", "--print"},
                    MAX_DROPBOX_READ, false);
            String raw = new String(captured.data, StandardCharsets.UTF_8);
            String filtered = filterDropbox(raw);
            byte[] data = filtered.getBytes(StandardCharsets.UTF_8);
            if (data.length == 0) {
                report.notes.add(label + ": 最近记录中没有 ANR / OOM / crash 条目");
                return;
            }
            byte[] trimmed = trimTo(data, MAX_DROPBOX_BYTES, false);
            save(report, "dropbox-anr-oom.txt", trimmed, captured.truncated || trimmed.length < data.length,
                    label + " / ANR·OOM·crash");
        } catch (Throwable t) {
            report.notes.add(label + " 失败: " + describe(t));
        }
    }

    private static void collectLogcat(Report report, String name, String buffer,
                                      Pattern pattern, String label, boolean canReadAllLogs) {
        try {
            Captured captured = commandOutput(new String[]{"logcat", "-b", buffer, "-d", "-v", "threadtime"},
                    MAX_LOGCAT_READ, false);
            String raw = new String(captured.data, StandardCharsets.UTF_8);
            Filtered filtered = filterLogcat(raw, buffer, pattern, canReadAllLogs);
            byte[] data = filtered.text.getBytes(StandardCharsets.UTF_8);
            byte[] trimmed = trimTo(data, MAX_LOGCAT_BYTES, false);
            save(report, name, trimmed, captured.truncated || trimmed.length < data.length,
                    label + " / " + filtered.lines + " 行");
        } catch (Throwable t) {
            report.notes.add(label + " 失败: " + describe(t));
        }
    }

    private static String filterDropbox(String raw) {
        // 先按条目拆开，再倒着挑最近的几条。只看整段文本里有没有 "crash"
        // 会把每条 system_app_crash 都算成命中，既跑偏又挤满诊断包。
        List<String> matched = new ArrayList<>();
        for (String block : DROPBOX_SEPARATOR.split(raw)) {
            String trimmed = block.trim();
            if (trimmed.isEmpty() || trimmed.startsWith("Drop box contents")) continue;
            java.util.regex.Matcher header = DROPBOX_HEADER.matcher(trimmed);
            if (!header.find()) continue;
            if (!DROPBOX_RELEVANT.matcher(header.group(1)).find()) continue;
            matched.add(trimmed);
        }
        if (matched.isEmpty()) return "";
        // 从最新的条目往回取，输出仍按时间正序，手机上看因果不颠倒。
        List<String> picked = new ArrayList<>();
        for (int i = matched.size() - 1; i >= 0 && picked.size() < MAX_DROPBOX_ENTRIES; i--) {
            picked.add(0, matched.get(i));
        }
        StringBuilder out = new StringBuilder();
        for (String block : picked) {
            if (out.length() > 0) out.append("========================================\n");
            out.append(block).append('\n');
        }
        return out.toString();
    }

    /** 全量 logcat 需要 READ_LOGS（或以 root / system / log 组运行）。 */
    private static boolean canReadAllLogs(Context context) {
        try {
            return context.checkSelfPermission("android.permission.READ_LOGS")
                    == android.content.pm.PackageManager.PERMISSION_GRANTED;
        } catch (Throwable t) {
            return false;
        }
    }

    /** 给 JVM 单测用的入口：过滤逻辑不碰 Android，可以在本地直接验。 */
    static String filterDropboxForTest(String raw) {
        return filterDropbox(raw);
    }

    /** 给 JVM 单测用的入口：环形读取必须只占 limit 的内存。 */
    static byte[] readForTest(InputStream input, long limit, boolean keepHead) throws Exception {
        return read(input, limit, keepHead).data;
    }

    /** 给 JVM 单测用的入口：logcat 的过滤与「读不到」提示必须区分开。 */
    static String filterLogcatForTest(String raw, String buffer, Pattern pattern, boolean canReadAllLogs) {
        return filterLogcat(raw, buffer, pattern, canReadAllLogs).text;
    }

    /** 只保留命中行；一行都没有时说清楚是「没有事件」还是「没权限看」。 */
    private static Filtered filterLogcat(String raw, String buffer, Pattern pattern, boolean canReadAllLogs) {
        StringBuilder filtered = new StringBuilder();
        int lines = 0;
        for (String line : raw.split("\\n")) {
            if (pattern.matcher(line).find()) {
                filtered.append(line).append('\n');
                lines++;
            }
        }
        if (lines == 0) {
            filtered.append("(最近 ").append(buffer).append(" 缓冲区中没有匹配的 ANR / OOM 事件)");
            if (!canReadAllLogs) filtered.append("；缺少 READ_LOGS，只看到本应用的日志");
            filtered.append('\n');
        }
        return new Filtered(filtered.toString(), lines);
    }

    private static boolean save(Report report, String name, byte[] data, boolean truncated, String label) {
        if (data.length == 0) return false;
        if (report.bytes + data.length > MAX_TOTAL_BYTES) {
            report.notes.add(label + ": 跳过（系统日志总上限 " + (MAX_TOTAL_BYTES / 1024) + " KB 已满）");
            return false;
        }
        File file = new File(report.dir, name);
        try {
            File parent = file.getParentFile();
            if (parent != null && !parent.exists() && !parent.mkdirs()) {
                throw new java.io.IOException("无法创建目录 " + parent.getAbsolutePath());
            }
            try (FileOutputStream output = new FileOutputStream(file)) {
                output.write(data);
            }
            report.bytes += data.length;
            report.fileCount++;
            report.notes.add(label + ": " + (truncated ? "已截断为 " : "") + data.length
                    + " bytes -> system/" + name);
            return true;
        } catch (Throwable t) {
            report.notes.add(label + " 写入失败: " + describe(t));
            return false;
        }
    }

    private static Captured commandOutput(String[] command, long limit, boolean keepHead) throws Exception {
        Result result = exec(command, limit, keepHead, COMMAND_TIMEOUT_MS);
        if (result.exitCode != 0 || !result.error.isEmpty()) {
            throw new IOException("exit=" + result.exitCode + "，"
                    + (result.error.isEmpty() ? "无错误输出" : result.error));
        }
        return result.captured;
    }

    /**
     * 同时排空 stdout 和 stderr，进程退出及两路输出共享同一个截止时间。
     * 权限错误留在 stderr，避免被当成「没有匹配的系统事件」。
     */
    static Result exec(String[] command, long limit, boolean keepHead, long timeoutMs) throws Exception {
        if (Thread.currentThread().isInterrupted()) throw new InterruptedException();
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs);
        Process process = new ProcessBuilder(command).start();
        FutureTask<Captured> stdout = capture(process.getInputStream(), limit, keepHead, "uni-log-stdout");
        FutureTask<Captured> stderr = capture(process.getErrorStream(), 2048, true, "uni-log-stderr");
        try {
            process.getOutputStream().close();
            int exitCode = waitForExit(process, deadline);
            Captured output = stdout.get(remainingNanos(deadline), TimeUnit.NANOSECONDS);
            Captured error = stderr.get(remainingNanos(deadline), TimeUnit.NANOSECONDS);
            String message = new String(error.data, StandardCharsets.UTF_8).trim();
            if (message.length() > 500) message = message.substring(0, 500) + "…";
            return new Result(output, message, exitCode);
        } catch (TimeoutException timeout) {
            throw new TimeoutException("命令执行或读取输出超过 " + timeoutMs + " ms");
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw interrupted;
        } finally {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) process.destroyForcibly();
            else process.destroy();
            stdout.cancel(true);
            stderr.cancel(true);
        }
    }

    private static FutureTask<Captured> capture(InputStream stream, long limit, boolean keepHead, String name) {
        FutureTask<Captured> task = new FutureTask<>(() -> {
            try (InputStream input = stream) {
                return read(input, limit, keepHead);
            }
        });
        Thread reader = new Thread(task, name);
        reader.setDaemon(true);
        reader.start();
        return task;
    }

    private static int waitForExit(Process process, long deadline) throws InterruptedException, TimeoutException {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (!process.waitFor(remainingNanos(deadline), TimeUnit.NANOSECONDS)) throw new TimeoutException();
            return process.exitValue();
        }
        // API 24–25 仅支持无期限的 waitFor()，用带截止时间的探测兼容。
        while (true) {
            try {
                return process.exitValue();
            } catch (IllegalThreadStateException running) {
                TimeUnit.NANOSECONDS.sleep(Math.min(remainingNanos(deadline), TimeUnit.MILLISECONDS.toNanos(20)));
            }
        }
    }

    private static long remainingNanos(long deadline) throws TimeoutException {
        long remaining = deadline - System.nanoTime();
        if (remaining <= 0) throw new TimeoutException();
        return remaining;
    }

    /**
     * 读取命令输出，内存占用始终受 {@code limit} 约束。
     *
     * <p>保留尾部时用固定大小的环形字节区，读多少都只占 limit 的内存。
     * 之前「先全读进 ByteArrayOutputStream，最后再裁尾」的做法在 dropbox
     * 上会先吃下整个缓冲区，诊断导出就可能在低内存车机上被系统杀掉。
     */
    private static Captured read(InputStream input, long limit, boolean keepHead) throws Exception {
        int capacity = (int) Math.max(1L, limit);
        byte[] window = new byte[capacity];
        int filled = 0;
        int writeAt = 0;
        long total = 0L;
        byte[] buffer = new byte[8192];
        int read;
        while ((read = input.read(buffer)) > 0) {
            total += read;
            if (keepHead) {
                int room = capacity - filled;
                if (room <= 0) continue;
                int take = Math.min(read, room);
                System.arraycopy(buffer, 0, window, filled, take);
                filled += take;
            } else {
                int offset = 0;
                while (offset < read) {
                    int take = Math.min(read - offset, capacity - writeAt);
                    System.arraycopy(buffer, offset, window, writeAt, take);
                    writeAt = (writeAt + take) % capacity;
                    filled = Math.min(capacity, filled + take);
                    offset += take;
                }
            }
        }
        byte[] data;
        if (keepHead || filled < capacity) {
            data = Arrays.copyOf(window, keepHead ? filled : writeAt);
        } else {
            data = new byte[capacity];
            System.arraycopy(window, writeAt, data, 0, capacity - writeAt);
            System.arraycopy(window, 0, data, capacity - writeAt, writeAt);
        }
        return new Captured(data, total > data.length);
    }

    private static byte[] trimTo(byte[] data, long limit, boolean keepHead) {
        if (data.length <= limit) return data;
        int size = (int) limit;
        return keepHead ? Arrays.copyOf(data, size) : Arrays.copyOfRange(data, data.length - size, data.length);
    }

    private static String describe(Throwable t) {
        String message = t.getMessage();
        return t.getClass().getSimpleName() + (message == null || message.isEmpty() ? "" : ": " + message);
    }

    static final class Captured {
        final byte[] data;
        final boolean truncated;

        Captured(byte[] data, boolean truncated) {
            this.data = data;
            this.truncated = truncated;
        }
    }

    /** 一次命令执行的产物：输出、错误与退出码。 */
    static final class Result {
        final Captured captured;
        final String error;
        final int exitCode;

        Result(Captured captured, String error, int exitCode) {
            this.captured = captured;
            this.error = error;
            this.exitCode = exitCode;
        }
    }

    /** 过滤后的 logcat 文本与命中行数。 */
    private static final class Filtered {
        final String text;
        final int lines;

        Filtered(String text, int lines) {
            this.text = text;
            this.lines = lines;
        }
    }
}
