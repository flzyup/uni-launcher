package xyz.i4o.uni.launcher;

import android.content.Context;
import android.content.pm.PackageInfo;
import android.os.Build;
import android.util.DisplayMetrics;
import android.util.Log;
import java.io.BufferedWriter;
import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * 实车测试本地落盘日志器：同步写 logcat + 异步追加写入外部私有目录文件。
 *
 * <p>路径：{@code <externalFilesDir>/logs/uni_showroom_test.log}
 * （常见完整路径：{@code /sdcard/Android/data/xyz.i4o.uni.launcher/files/logs/uni_showroom_test.log}）。
 * 无需额外存储权限，车机文件管理器可直接复制到 U 盘。单文件上限 4MB，超限轮转保留 1 份备份。
 */
public final class TestFileLogger {
    private static final String FILE_NAME = "uni_showroom_test.log";
    private static final String BACKUP_NAME = "uni_showroom_test.log.1";
    private static final long MAX_BYTES = 4L * 1024 * 1024;

    private static final ExecutorService IO = Executors.newSingleThreadExecutor(r -> {
        Thread t = new Thread(r, "UniTestLogIO");
        t.setDaemon(true);
        return t;
    });
    private static final ThreadLocal<SimpleDateFormat> TIME_FMT = ThreadLocal.withInitial(
            () -> new SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS", Locale.ROOT));

    private static volatile File logFile;
    private static volatile boolean initialized;

    private TestFileLogger() {}

    public static synchronized void init(Context context) {
        if (initialized || context == null) return;
        Context app = context.getApplicationContext();
        File dir = app.getExternalFilesDir("logs");
        if (dir == null) dir = new File(app.getFilesDir(), "logs");
        if (!dir.exists()) dir.mkdirs();
        logFile = new File(dir, FILE_NAME);
        initialized = true;

        String version = "unknown";
        try {
            PackageInfo pi = app.getPackageManager().getPackageInfo(app.getPackageName(), 0);
            version = pi.versionName + " (" + pi.versionCode + ")";
        } catch (Exception ignored) {}
        DisplayMetrics dm = app.getResources().getDisplayMetrics();
        String banner = String.format(Locale.ROOT,
                "========== SESSION START | app=%s | model=%s device=%s sdk=%d | screen=%dx%d dpr=%.2f | file=%s ==========",
                version, Build.MODEL, Build.DEVICE, Build.VERSION.SDK_INT,
                dm.widthPixels, dm.heightPixels, dm.density, logFile.getAbsolutePath());
        i("UniTestLog", banner);
    }

    public static String path() {
        File f = logFile;
        return f != null ? f.getAbsolutePath() : "";
    }

    public static void i(String tag, String message) {
        Log.i(tag, message);
        enqueue("I", tag, message, null);
    }

    public static void w(String tag, String message) {
        Log.w(tag, message);
        enqueue("W", tag, message, null);
    }

    public static void w(String tag, String message, Throwable error) {
        Log.w(tag, message, error);
        enqueue("W", tag, message, error);
    }

    public static void e(String tag, String message, Throwable error) {
        Log.e(tag, message, error);
        enqueue("E", tag, message, error);
    }

    private static void enqueue(String level, String tag, String message, Throwable error) {
        File target = logFile;
        if (target == null) return;
        String ts = TIME_FMT.get().format(new Date());
        String thread = Thread.currentThread().getName();
        String stack = null;
        if (error != null) {
            StringWriter sw = new StringWriter();
            error.printStackTrace(new PrintWriter(sw));
            stack = sw.toString();
        }
        final String line = ts + " " + level + "/" + tag + " [" + thread + "] " + message
                + (stack != null ? "\n" + stack : "\n");
        try {
            IO.execute(() -> writeLine(target, line));
        } catch (Exception ignored) {}
    }

    private static void writeLine(File target, String line) {
        try {
            File parent = target.getParentFile();
            if (parent != null && !parent.exists()) parent.mkdirs();
            if (target.exists() && target.length() >= MAX_BYTES) {
                File backup = new File(parent, BACKUP_NAME);
                if (backup.exists()) backup.delete();
                target.renameTo(backup);
            }
            try (BufferedWriter writer = new BufferedWriter(
                    new OutputStreamWriter(new FileOutputStream(target, true), StandardCharsets.UTF_8))) {
                writer.write(line);
                writer.flush();
            }
        } catch (Exception ignored) {}
    }
}
