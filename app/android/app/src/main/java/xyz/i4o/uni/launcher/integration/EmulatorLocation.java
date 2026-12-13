package xyz.i4o.uni.launcher.integration;

import android.content.Context;
import android.content.SharedPreferences;
import android.location.Criteria;
import android.location.Location;
import android.location.LocationManager;
import android.location.LocationProvider;
import android.os.*;
import java.util.HashSet;
import java.util.Set;
import org.json.JSONObject;

/** Stationary WGS84 fix. Never installs a test provider on physical hardware. */
public final class EmulatorLocation {
    /** Verified high-fidelity mock approaches and directional test targets. */
    public enum TestTarget {
        LEFT("left","左转测试",31.233055,121.471748,54.86f,"人民大道 × 西藏中路 · 西向东","人民公园北门",31.2368,121.4717),
        STRAIGHT("straight","直行测试",31.22965,121.47400,165.0f,"西藏南路 × 金陵东路 · 北向南","老西门",31.2190,121.4810),
        RIGHT("right","右转测试",31.233055,121.471748,54.86f,"人民大道 × 西藏中路 · 西向东","上海博物馆",31.2286,121.4756);

        public final String key,label,intersectionLabel,destName;
        public final double lat,lon,destLat,destLon;
        public final float bearing;

        TestTarget(String key,String label,double lat,double lon,float bearing,String intersectionLabel,String destName,double destLat,double destLon){
            this.key=key;this.label=label;this.lat=lat;this.lon=lon;this.bearing=bearing;
            this.intersectionLabel=intersectionLabel;this.destName=destName;this.destLat=destLat;this.destLon=destLon;
        }

        public static TestTarget of(String value){
            for(TestTarget target:values())if(target.key.equals(value))return target;
            return null;
        }
    }

    // Default WGS84 fix: 6 m before OSM signal node 601145301, eastbound Renmin Avenue.
    public static final double LATITUDE=31.233055,LONGITUDE=121.471748;
    public static final float BEARING=54.86f;
    public static final String LABEL="人民大道 × 西藏中路 · 西向东";
    private static final String OWNED="uniSimulationProviders";
    private final Context context;
    private final SharedPreferences prefs;
    private final Runnable changed;
    private final Handler main=new Handler(Looper.getMainLooper());
    private Handler worker;
    private Boolean requested;
    private volatile boolean active;
    private volatile String reason="";
    private volatile double currentLat=LATITUDE,currentLon=LONGITUDE;
    private volatile float currentBearing=BEARING;
    private volatile String currentLabel=LABEL,currentTarget="";
    private LocationManager locations;
    private final Set<String> owned=new HashSet<>();
    public EmulatorLocation(Context context,SharedPreferences prefs,Runnable changed){
        this.context=context;this.prefs=prefs;this.changed=changed;
    }
    public static boolean supported(){
        return "ranchu".equals(Build.HARDWARE)||"goldfish".equals(Build.HARDWARE);
    }
    public synchronized boolean selectTarget(TestTarget target){
        if(target==null||!supported())return false;
        boolean moved=currentLat!=target.lat||currentLon!=target.lon||Float.compare(currentBearing,target.bearing)!=0;
        currentLat=target.lat;currentLon=target.lon;currentBearing=target.bearing;
        currentLabel=target.intersectionLabel;currentTarget=target.key;
        if(worker!=null&&active)worker.post(()->{
            try{inject();}catch(RuntimeException ignored){}
        });
        main.post(changed);
        return moved;
    }
    public synchronized void configure(boolean enabled){
        enabled=enabled&&supported();
        if(Boolean.valueOf(enabled).equals(requested)&&(!enabled||active))return;
        requested=enabled;
        if(worker==null){
            if(!enabled&&prefs.getStringSet(OWNED,java.util.Collections.emptySet()).isEmpty())return;
            if(!supported())return;
            HandlerThread thread=new HandlerThread("uni-sim-location");thread.start();worker=new Handler(thread.getLooper());
        }
        final boolean enable=enabled;
        worker.removeCallbacks(tick);
        worker.post(()->{
            cleanup();
            reason="";
            if(enable)try{
                locations=(LocationManager)context.getSystemService(Context.LOCATION_SERVICE);
                for(String provider:new String[]{LocationManager.GPS_PROVIDER,LocationManager.NETWORK_PROVIDER}){
                    locations.addTestProvider(provider,false,false,false,false,true,true,true,Criteria.POWER_LOW,Criteria.ACCURACY_FINE);
                    owned.add(provider);prefs.edit().putStringSet(OWNED,new HashSet<>(owned)).apply();
                    locations.setTestProviderEnabled(provider,true);
                    locations.setTestProviderStatus(provider,LocationProvider.AVAILABLE,null,SystemClock.elapsedRealtime());
                }
                inject();active=true;worker.postDelayed(tick,1000);
            }catch(RuntimeException error){
                cleanup();reason=error instanceof SecurityException?"请允许 UNI 桌面模拟位置":"模拟定位不可用："+error.getClass().getSimpleName();
            }
            main.post(changed);
        });
    }
    private final Runnable tick=new Runnable(){public void run(){
        if(!active)return;
        try{inject();worker.postDelayed(this,1000);}
        catch(RuntimeException error){cleanup();reason="模拟定位已停止："+error.getClass().getSimpleName();main.post(changed);}
    }};
    private void inject(){
        for(String provider:owned){
            Location fix=new Location(provider);fix.setLatitude(currentLat);fix.setLongitude(currentLon);
            fix.setAccuracy(3);fix.setAltitude(5);fix.setSpeed(0);fix.setBearing(currentBearing);
            fix.setTime(System.currentTimeMillis());fix.setElapsedRealtimeNanos(SystemClock.elapsedRealtimeNanos());
            locations.setTestProviderLocation(provider,fix);
        }
    }
    private void cleanup(){
        if(worker!=null)worker.removeCallbacks(tick);
        active=false;
        if(locations==null)locations=(LocationManager)context.getSystemService(Context.LOCATION_SERVICE);
        owned.addAll(prefs.getStringSet(OWNED,java.util.Collections.emptySet()));
        Set<String> remaining=new HashSet<>();
        for(String provider:owned)try{locations.removeTestProvider(provider);}catch(IllegalArgumentException absent){}
            catch(RuntimeException unavailable){remaining.add(provider);}
        owned.clear();owned.addAll(remaining);
        prefs.edit().putStringSet(OWNED,new HashSet<>(remaining)).apply();
    }
    public JSONObject snapshot(){
        JSONObject value=new JSONObject();try{value.put("supported",supported()).put("locationActive",active).put("reason",reason)
            .put("locationLabel",currentLabel).put("latitude",currentLat).put("longitude",currentLon).put("bearing",currentBearing)
            .put("coordinateSystem","WGS84").put("naviTarget",currentTarget);}catch(Exception ignored){}
        return value;
    }
}
