package xyz.i4o.uni.adbbridge;

import android.content.Context;
import java.lang.reflect.Method;
import java.net.InetSocketAddress;
import java.net.Socket;

/**
 * Merged from unified-adb: hidden SystemProperties + ctl.restart / UsbManager fallback + port probe.
 */
public final class AndroidAccess {
    public static String property(String key) throws Exception {
        String value = (String) Class.forName("android.os.SystemProperties")
                .getMethod("get", String.class)
                .invoke(null, key);
        return value == null ? "" : value;
    }

    public static void setProperty(String key, String value) throws Exception {
        Class.forName("android.os.SystemProperties")
                .getMethod("set", String.class, String.class)
                .invoke(null, key, value);
    }

    public static long currentUsb(Context context) throws Exception {
        Object manager = context.getSystemService(Context.USB_SERVICE);
        if (manager == null) throw new IllegalStateException("系统未提供 USB 管理服务");
        return ((Long) manager.getClass().getMethod("getCurrentFunctions").invoke(manager)).longValue();
    }

    public static void requestUsb(Context context, long functions) throws Exception {
        Object manager = context.getSystemService(Context.USB_SERVICE);
        if (manager == null) throw new IllegalStateException("系统未提供 USB 管理服务");
        Method set = manager.getClass().getMethod("setCurrentFunctions", long.class);
        set.invoke(manager, functions);
    }

    public static void restartAdbd(Context context) throws Exception {
        try {
            setProperty("ctl.restart", "adbd");
            return;
        } catch (Exception controlDenied) {
            if (context.checkSelfPermission("android.permission.MANAGE_USB") != 0) {
                throw controlDenied;
            }
            long original = currentUsb(context);
            try {
                requestUsb(context, original == 4L ? 0L : 4L);
                Thread.sleep(1500);
            } finally {
                requestUsb(context, original);
            }
        }
    }

    public static boolean portOpen() {
        Socket socket = new Socket();
        try {
            socket.connect(new InetSocketAddress("127.0.0.1", 5555), 350);
            return true;
        } catch (Exception ignored) {
            return false;
        } finally {
            try {
                socket.close();
            } catch (Exception ignored) {
            }
        }
    }

    public static boolean waitForPort(boolean expected) throws InterruptedException {
        for (int attempt = 0; attempt < 28; attempt++) {
            if (portOpen() == expected) return true;
            Thread.sleep(350);
        }
        return portOpen() == expected;
    }

    /** ctl.restart 成功但 5555 仍未监听时，拔插一次 USB gadget 逼 adbd 重新读端口。 */
    public static void bounceUsb(Context context) throws Exception {
        if (context.checkSelfPermission("android.permission.MANAGE_USB") != 0) {
            throw new SecurityException("缺少 MANAGE_USB");
        }
        long original = currentUsb(context);
        try {
            requestUsb(context, original == 4L ? 0L : 4L);
            Thread.sleep(1500);
        } finally {
            requestUsb(context, original);
        }
    }

    public static String describe(Throwable error) {
        StringBuilder text = new StringBuilder();
        Throwable current = error;
        while (current != null) {
            if (text.length() > 0) text.append("; ");
            text.append(current.getClass().getSimpleName());
            if (current.getMessage() != null && !current.getMessage().isEmpty()) {
                text.append(": ").append(current.getMessage());
            }
            current = current.getCause();
        }
        return text.toString();
    }
}
