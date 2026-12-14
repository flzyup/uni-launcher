package xyz.i4o.uni.launcher.integration;

import android.app.AppOpsManager;
import android.content.ClipData;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Build;
import android.os.Process;
import android.provider.OpenableColumns;
import android.provider.Settings;
import java.io.File;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * Shared APK install permission checks, installer Intent construction, and
 * ContentProvider metadata responses for Android 8+ / IP753 Android 9.
 */
public final class PackageInstallHelper {
    private static final String OPSTR_REQUEST_INSTALL_PACKAGES = "android:request_install_packages";
    private static final String APK_MIME = "application/vnd.android.package-archive";

    private PackageInstallHelper() {}

    /**
     * Evaluate whether package installation is permitted across standard AppOps and
     * platform-signed permission grants. Some Android 9 OEM Settings UIs display
     * "允许来自此来源的应用" as ON when signature-level REQUEST_INSTALL_PACKAGES or
     * INSTALL_PACKAGES is granted while AppOps stays MODE_DEFAULT, even if
     * PackageManager.canRequestPackageInstalls() still returns false.
     */
    public static boolean canRequestPackageInstalls(
            int sdkInt,
            boolean pmCanRequest,
            boolean hasInstallPackagesPermission,
            boolean hasRequestInstallPermission,
            int appOpMode) {
        if (sdkInt < 26) return true;
        if (pmCanRequest || hasInstallPackagesPermission) return true;
        if (appOpMode == AppOpsManager.MODE_ALLOWED) return true;
        return appOpMode == AppOpsManager.MODE_DEFAULT && hasRequestInstallPermission;
    }

    /** Check whether the current app is allowed to start the system APK installer. */
    public static boolean canInstallPackages(Context context) {
        return canInstallPackages(context, false);
    }

    /** Check install permission and optionally emit an OTA diagnostic line when blocked/inspected. */
    public static boolean canInstallPackages(Context context, boolean logDetails) {
        int sdkInt = Build.VERSION.SDK_INT;
        if (sdkInt < 26) return true;
        PackageManager pm = context.getPackageManager();
        boolean pmCanRequest = false;
        try {
            pmCanRequest = pm.canRequestPackageInstalls();
        } catch (RuntimeException ignored) {}
        boolean hasInstall = context.checkSelfPermission("android.permission.INSTALL_PACKAGES")
                == PackageManager.PERMISSION_GRANTED;
        boolean hasRequestInstall = context.checkSelfPermission("android.permission.REQUEST_INSTALL_PACKAGES")
                == PackageManager.PERMISSION_GRANTED;
        int mode = readInstallAppOpMode(context);
        boolean allowed = canRequestPackageInstalls(sdkInt, pmCanRequest, hasInstall, hasRequestInstall, mode);
        if (logDetails) {
            UniLog.i(LogTags.OTA, "安装权限检查",
                    "allowed", allowed,
                    "pmCanRequest", pmCanRequest,
                    "installPerm", hasInstall,
                    "requestInstallPerm", hasRequestInstall,
                    "appOpMode", mode);
        }
        return allowed;
    }

    private static int readInstallAppOpMode(Context context) {
        try {
            AppOpsManager ops = (AppOpsManager) context.getSystemService(Context.APP_OPS_SERVICE);
            if (ops == null) return -1;
            return ops.checkOpNoThrow(OPSTR_REQUEST_INSTALL_PACKAGES, Process.myUid(), context.getPackageName());
        } catch (Throwable ignored) {
            return -1;
        }
    }

    /** Build the system Settings Intent for unknown-app-source authorization. */
    public static Intent buildUnknownSourcesIntent(Context context) {
        Intent settings = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:" + context.getPackageName()));
        settings.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        return settings;
    }

    /** Build an Android 9-compatible ACTION_INSTALL_PACKAGE Intent with ClipData and MIME grants. */
    public static Intent buildInstallIntent(Context context, Uri apkUri) {
        Intent install = new Intent(Intent.ACTION_INSTALL_PACKAGE);
        install.setDataAndType(apkUri, APK_MIME);
        install.putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true);
        install.putExtra(Intent.EXTRA_INSTALLER_PACKAGE_NAME, context.getPackageName());
        install.setClipData(ClipData.newRawUri("APK", apkUri));
        install.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
        return install;
    }

    /** Return display name and byte size expected by Android 9's package installer. */
    public static Cursor queryApkMetadata(File file, String[] projection) {
        if (file == null || !file.isFile()) return null;
        String[] columns = projection == null
                ? new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE}
                : projection;
        MatrixCursor cursor = new MatrixCursor(columns, 1);
        Object[] row = new Object[columns.length];
        for (int i = 0; i < columns.length; i++) {
            if (OpenableColumns.DISPLAY_NAME.equals(columns[i])) row[i] = file.getName();
            else if (OpenableColumns.SIZE.equals(columns[i])) row[i] = file.length();
        }
        cursor.addRow(row);
        return cursor;
    }
}
