package xyz.i4o.uni.launcher.integration;

import org.json.JSONArray;
import org.json.JSONObject;

/** Local 9.5 APK contracts, not a guessed SDK enum table. No Android dependencies. */
public final class AmapTrafficLightProtocol {
    public static final String STANDARD="AUTONAVI_STANDARD_BROADCAST_SEND";
    public static final String CRUISE="NAVITOOL_CRUISE_TRAFFIC_LIGHTS";
    public static final String MODIFIED_PACKAGE="com.autonavi.amapautp.yh";
    public static final int MAX_LIGHTS=16,MAX_JSON_LENGTH=16384;
    private AmapTrafficLightProtocol(){}

    /** null means unrelated/malformed; an empty array is an explicit clear. */
    public static JSONArray standard(JSONObject extras){
        if(!Integer.valueOf(60073).equals(integer(extras.opt("KEY_TYPE"))))return null;
        Integer direction=integer(extras.opt("dir")),status=integer(extras.opt("trafficLightStatus"));
        if(direction==null||status==null)return null;
        JSONArray result=new JSONArray();
        JSONObject signal=light(direction,status,seconds(extras.opt("redLightCountDownSeconds")),
            integer(extras.opt("waitRound")),null);
        // 标准广播（KEY_TYPE 60073）的 dir/status 与巡航通道**不是同一套枚举**：
        // analysis/amap-traffic-evidence.json:69 早就写明
        // "yh CameraLightInfo cruise only; do not apply to standard dir/status"。
        // 2026-11-15 用三张实车现场照片 + 日志逐秒对齐实测出的真表：
        //   dir    1=左转、4=直行
        //   status 1=红、4=绿
        // 依据：该路口左转相位 85s 红(dir1/status1) → 31s 绿(dir1/status4) 交替两轮，
        // 倒计时与高德界面逐秒吻合；直行路段抓到 (dir4/status1) 对应红灯 24，
        // (dir4/status4) 对应绿灯 8。沿用巡航表会导致「红灯显示绿、绿灯显示灰」。
        // 表外的值仍然是 unknown，不猜；原始值留在 rawDirection/rawStatus 里。
        String dir=direction==1?"left":direction==2?"right":direction==3?"uturn":direction==4?"straight":"unknown";
        String lamp=status==1?"red":status==4?"green":"unknown";
        try{
            signal.put("direction",dir).put("lamp",lamp)
                .put("directionVerified",!"unknown".equals(dir))
                .put("lampVerified",!"unknown".equals(lamp));
        }catch(Exception ignored){}
        result.put(signal);
        // greenLightLastSecond has an unverified meaning and a channel gate.
        // Preserve it for diagnosis; never turn it into a green countdown.
        try{Integer green=integer(extras.opt("greenLightLastSecond"));if(green!=null)result.getJSONObject(0).put("rawGreenLightLastSecond",green);}catch(Exception ignored){}
        return result;
    }

    public static JSONArray cruise(String raw){
        if(raw==null||raw.length()>MAX_JSON_LENGTH)return null;
        try{
            JSONObject data=new JSONObject(raw);JSONArray input=data.optJSONArray("lights");
            if(input==null||input.length()>MAX_LIGHTS)return null;
            JSONArray result=new JSONArray();
            for(int i=0;i<input.length();i++){
                JSONObject item=input.optJSONObject(i);if(item==null)return null;
                Integer direction=integer(item.opt("direction")),status=integer(item.opt("status"));
                if(direction==null||status==null)return null; // Reject the batch, never keep half of it.
                JSONObject signal=light(direction,status,seconds(item.opt("countdown")),
                    integer(item.opt("waitNum")),integer(item.opt("showType")));
                // Verified in this yh APK: CameraLightInfo b/c ->
                // ElecticCameraInfo direction/type -> FloatViewUtils arrays.
                // TYPE_DIRECTIONS=[0,left_night,straight_night,right_night].
                String dir=direction==1?"left":direction==2?"straight":direction==3?"right":"unknown";
                // TYPE_BGS[0]=red_night, [1]=green_night. The yh floating UI
                // also renders index 2 with its green background, so keep that
                // observed display mapping for this display-only channel.
                String lamp=status==0?"red":status==1||status==2?"green":"unknown";
                signal.put("direction",dir).put("lamp",lamp)
                    .put("directionVerified",!"unknown".equals(dir))
                    .put("lampVerified",!"unknown".equals(lamp));
                result.put(signal);
            }
            return result;
        }catch(Exception ignored){return null;}
    }

    /**
     * Detect active turn-by-turn route guidance from AMap Auto standard broadcast extras.
     * Returns 1 when guidance starts/is active, 0 when explicitly ended/exited, or null if unrelated.
     * Cruise/map-browsing states do NOT return 1.
     */
    public static Integer navigationGuidanceState(JSONObject extras){
        Integer keyType=integer(extras.opt("KEY_TYPE"));
        if(Integer.valueOf(10019).equals(keyType)){
            Integer state=integer(extras.opt("EXTRA_STATE"));
            if(state==null)return null;
            if(state==8||state==10)return 1;
            if(state==9||state==11||state==12||state==4)return 0;
            return null;
        }
        if(Integer.valueOf(10001).equals(keyType)){
            Integer routeRemain=integer(extras.opt("ROUTE_REMAIN_DIS"));
            Integer segRemain=integer(extras.opt("SEG_REMAIN_DIS"));
            if((routeRemain!=null&&routeRemain>=0)||(segRemain!=null&&segRemain>=0))return 1;
        }
        return null;
    }

    /**
     * Parse turn-by-turn guidance fields from AMap Auto standard broadcast
     * ({@code KEY_TYPE = 10001}). Returns {@code null} for unrelated broadcasts.
     */
    public static JSONObject parseGuidance(JSONObject extras){
        if(extras==null||!Integer.valueOf(10001).equals(integer(extras.opt("KEY_TYPE"))))return null;
        Integer segRemain=integer(extras.opt("SEG_REMAIN_DIS"));
        Integer routeRemain=integer(extras.opt("ROUTE_REMAIN_DIS"));
        if((segRemain==null||segRemain<0)&&(routeRemain==null||routeRemain<0))return null;
        JSONObject out=new JSONObject();
        try{
            Integer icon=integer(extras.opt("ICON"));
            Integer routeTime=integer(extras.opt("ROUTE_REMAIN_TIME"));
            Integer limitedSpeed=integer(extras.opt("LIMITED_SPEED"));
            String nextRoad=cleanText(extras.opt("NEXT_ROAD_NAME"));
            String curRoad=cleanText(extras.opt("CUR_ROAD_NAME"));
            if(icon!=null&&icon>=0&&icon<=100)out.put("icon",icon);
            if(segRemain!=null&&segRemain>=0)out.put("segRemainDis",segRemain);
            if(routeRemain!=null&&routeRemain>=0)out.put("routeRemainDis",routeRemain);
            if(routeTime!=null&&routeTime>=0)out.put("routeRemainTime",routeTime);
            if(limitedSpeed!=null&&limitedSpeed>0&&limitedSpeed<=260)out.put("limitedSpeed",limitedSpeed);
            if(!nextRoad.isEmpty())out.put("nextRoadName",nextRoad);
            if(!curRoad.isEmpty())out.put("curRoadName",curRoad);
        }catch(Exception ignored){}
        return out.length()==0?null:out;
    }

    private static String cleanText(Object value){
        if(!(value instanceof CharSequence))return "";
        String s=value.toString().trim();
        return s.length()>64?s.substring(0,64):s;
    }

    private static JSONObject light(int direction,int status,Integer seconds,Integer wait,Integer show){
        JSONObject result=new JSONObject();try{
            result.put("rawDirection",direction).put("rawStatus",status)
                .put("direction","unknown").put("lamp","unknown")
                .put("countdownSeconds",seconds==null?JSONObject.NULL:seconds);
            if(wait!=null)result.put("rawWait",wait);
            if(show!=null)result.put("rawShowType",show);
        }catch(Exception ignored){}return result;
    }

    private static Integer seconds(Object value){Integer n=integer(value);return n!=null&&n>=0&&n<=999?n:null;}
    private static Integer integer(Object value){
        // Bundle/JSON numeric types only: never accept strings, booleans or fractions.
        if(!(value instanceof Number))return null;
        double n=((Number)value).doubleValue();
        if(Double.isNaN(n)||Double.isInfinite(n)||n<Integer.MIN_VALUE||n>Integer.MAX_VALUE||n!=Math.rint(n))return null;
        return (int)n;
    }
}
