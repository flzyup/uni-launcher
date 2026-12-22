package xyz.i4o.uni.launcher.integration;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import java.io.File;
import java.io.FileNotFoundException;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/** Exposes only the validated update file to the system package installer. */
public final class OtaFileProvider extends ContentProvider {
  static boolean isReadOnlyMode(String mode) {
    return mode != null && mode.startsWith("r") && !mode.contains("w");
  }

  @Override public boolean onCreate(){ return true; }
  @Override public ParcelFileDescriptor openFile(Uri uri,String mode) throws FileNotFoundException {
    String segment=uri.getLastPathSegment();
    if (!isReadOnlyMode(mode) || !"update.apk".equals(segment)) {
      UniLog.fail(LogTags.OTA,"ota/download","reason","not-allowed","mode",mode,"segment",segment);
      throw new FileNotFoundException("not allowed");
    }
    File dir=new File(getContext().getFilesDir(),"ota");
    File f=new File(dir,"update.apk");
    if(!f.isFile()) {
      UniLog.fail(LogTags.OTA,"ota/download","reason","not-found");
      throw new FileNotFoundException("not found");
    }
    // The Dart downloader already verified size + SHA-256 and MainActivity.otaInstall()
    // already checked package identity and signature before starting the installer.
    // Avoid blocking the Binder hand-off by re-hashing and re-parsing the APK here.
    UniLog.i(LogTags.OTA,"更新文件已提供给安装器","name",segment,"bytes",f.length(),"mode",mode);
    return ParcelFileDescriptor.open(f,ParcelFileDescriptor.MODE_READ_ONLY);
  }
  @Override public String getType(Uri u){return "application/vnd.android.package-archive";}
  @Override public Cursor query(Uri u,String[] p,String s,String[] a,String o){
    if(!"update.apk".equals(u.getLastPathSegment())||getContext()==null)return null;
    File f=new File(new File(getContext().getFilesDir(),"ota"),"update.apk");
    return PackageInstallHelper.queryApkMetadata(f,p);
  }
  @Override public Uri insert(Uri u,ContentValues v){return null;}
  @Override public int delete(Uri u,String s,String[] a){return 0;}
  @Override public int update(Uri u,ContentValues v,String s,String[] a){return 0;}
}
