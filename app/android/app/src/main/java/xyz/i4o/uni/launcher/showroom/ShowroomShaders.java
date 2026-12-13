package xyz.i4o.uni.launcher.showroom;

/**
 * 全部画面都由这两组 GLSL ES 1.00 着色器程序化生成：没有贴图、没有环境图。
 * 车漆/玻璃/镀铬的反射来自一个解析式的「影棚」环境函数（顶灯条、侧灯箱、地平线、
 * 一条随时间绕车旋转的扫光），车模转动时高光会在车身上流动。
 */
final class ShowroomShaders {
    private ShowroomShaders() {}

    static final String CAR_VERTEX = ""
            + "attribute vec3 aPos;\n"
            + "attribute vec4 aNrm;\n"
            + "uniform mat4 uViewProj;\n"
            + "uniform mat4 uModel;\n"
            + "uniform vec3 uCenter;\n"
            + "uniform vec3 uHalf;\n"
            + "varying vec3 vWorld;\n"
            + "varying vec3 vNormal;\n"
            + "varying float vLocalY;\n"
            + "varying float vAo;\n"
            + "void main(){\n"
            + "  vec3 p=uCenter+aPos*uHalf;\n"
            + "  vec4 w=uModel*vec4(p,1.0);\n"
            + "  vWorld=w.xyz;\n"
            + "  vLocalY=p.y;\n"
            + "  vNormal=mat3(uModel)*aNrm.xyz;\n"
            // 离线烘焙的 3D 体素 AO 存在 aNrm.w（兼容旧网格 0 -> 1.0）
            + "  vAo=aNrm.w>0.02?clamp(aNrm.w,0.14,1.0):1.0;\n"
            + "  gl_Position=uViewProj*w;\n"
            + "}\n";

    /**
     * HDR RGBM 汽车摄影棚球面环境贴图。
     *
     * <p>820A / Adreno 530 优化：原本 sampleEnv() 被调用三次（漫反射、粗糙度反射、
     * 清漆反射），每次都同时采样 sharp + blur 两张贴图，共 6 次纹理采样。
     * 由于漫反射只需模糊环境、清漆只需清晰环境，且二者都用同一反射向量 R，
     * 这里把采样合并为 R 方向 sharp/blur 各一次 + N 方向 blur 一次，共 3 次，
     * dirToUv 的 atan/asin 也从 3 次降到 2 次。数学上完全等价、零画质差异。
     */
    private static final String ENV = ""
            + "uniform sampler2D uEnvSharp;\n"
            + "uniform sampler2D uEnvBlur;\n"
            + "uniform float uEnvGain;\n"
            + "vec2 dirToUv(vec3 d){\n"
            + "  float u=atan(d.z,d.x)*0.15915494+0.5;\n"
            + "  float v=asin(clamp(d.y,-1.0,1.0))*0.31830989+0.5;\n"
            + "  return vec2(u,1.0-v);\n"
            + "}\n"
            + "vec3 decodeRgbm(vec4 t){return t.rgb*(t.a*4.0);}\n"
            + "vec3 aces(vec3 x){\n"
            + "  return clamp((x*(2.51*x+0.03))/(x*(2.43*x+0.59)+0.14),0.0,1.0);\n"
            + "}\n";

    static final String CAR_FRAGMENT = ""
            + "precision mediump float;\n"
            + "varying vec3 vWorld;\n"
            + "varying vec3 vNormal;\n"
            + "varying float vLocalY;\n"
            + "varying float vAo;\n"
            + "uniform vec3 uEye;\n"
            + "uniform vec3 uLight;\n"
            + "uniform vec3 uBase;\n"
            + "uniform vec4 uMat;\n" // x=diffuse 系数, y=粗糙度, z=金属度, w=清漆
            + "uniform vec3 uEmit;\n"
            + "uniform float uMirror;\n"
            + "uniform float uExposure;\n"
            + "uniform float uAlpha;\n"
            + "uniform float uHeadlightMode;\n"
            + ENV
            + "void main(){\n"
            + "  vec3 V=normalize(uEye-vWorld);\n"
            + "  vec3 N=normalize(vNormal);\n"
            + "  if(dot(N,V)<0.0)N=-N;\n"
            + "  vec3 R=reflect(-V,N);\n"
            + "  float nv=max(dot(N,V),0.001);\n"
            + "  float fPow=pow(1.0-nv,5.0);\n"
            + "  float F=0.04+0.96*fPow;\n"
            + "  float ndl=max(dot(N,uLight),0.0);\n"
            + "  vec3 H=normalize(uLight+V);\n"
            + "  float ndh=max(dot(N,H),0.0);\n"
            // 结合离线烘焙的 3D 体素 AO，让门缝、轮拱、格栅、轮毂深处呈现扎实暗部
            + "  float ao=vAo;\n"
            + "  float specAo=mix(0.32,1.0,ao);\n"
            + "  float coatClamped=clamp(uMat.w,0.0,1.0);\n"
            // 金属漆双层 Flop：正视面通透明快，掠射折面深邃沉稳
            + "  float flop=mix(1.0,mix(0.62,1.14,pow(nv,0.65)),uMat.z*coatClamped);\n"
            // 漫反射：模糊 IBL + 柔和天穹/地面反弹 + 主棚拍灯（让极昼白通透不发灰，暗夜黑不发白）
            // 三次环境采样合并为 3 次纹理采样：R 方向 sharp+blur 各一次（清漆与金属共用），
            // N 方向只需 blur；等价替换 sampleEnv(N,1.0)/sampleEnv(R,uMat.y)/sampleEnv(R,0.02)。
            + "  vec2 uvN=dirToUv(N);\n"
            + "  vec2 uvR=dirToUv(R);\n"
            + "  vec3 envSharp=decodeRgbm(texture2D(uEnvSharp,uvR))*uEnvGain;\n"
            + "  vec3 envBlur=decodeRgbm(texture2D(uEnvBlur,uvR))*uEnvGain;\n"
            + "  vec3 irr=decodeRgbm(texture2D(uEnvBlur,uvN))*uEnvGain*0.82+vec3(0.18)*(0.5+0.5*N.y);\n"
            + "  vec3 diff=uBase*flop*(irr+vec3(0.85)*ndl)*uMat.x*(1.0-uMat.z*0.60)*ao;\n"
            // 底层镜面/金属反射：严格遵循 PBR 金属着色（F0 由基色着色，清漆覆盖下衰减底层介电反射，杜绝黑漆泛白雾）
            + "  vec3 envRough=mix(envSharp,envBlur,smoothstep(0.04,0.55,uMat.y));\n"
            + "  vec3 f0=mix(vec3(0.04*(1.0-coatClamped*0.80)),uBase,uMat.z);\n"
            + "  vec3 fBase=f0+(max(vec3(1.0-uMat.y),f0)-f0)*fPow*(1.0-coatClamped*0.70);\n"
            + "  vec3 specBase=envRough*fBase*mix(1.0,0.80,uMat.y)*specAo;\n"
            // 顶层无色清漆：复用 R 方向的清晰 HDR 棚拍环境贴图（带刀锋反光带）
            + "  vec3 coatEnv=envSharp;\n"
            + "  float coatAmt=F*uMat.w;\n"
            + "  vec3 coat=coatEnv*coatAmt*specAo;\n"
            // 主灯高光：清漆锐利高光 + 基色着色的金属漆珠光闪点
            + "  float coatSpec=pow(ndh,160.0)*0.42*uMat.w*specAo;\n"
            + "  vec3 flakeSpec=uBase*pow(ndh,mix(64.0,18.0,uMat.y))*0.36*uMat.z*specAo;\n"
            + "  vec3 emitCol=uEmit;\n"
            // 前大灯按离地高度分层点亮：近光(1)亮北极之光日行灯 + 格栅主大灯（温润白），
            // 远光(2)同步点亮下层辅助灯并提升格栅主灯为高穿透冷蓝白强光。
            + "  if(uHeadlightMode>0.01){\n"
            + "    float low=clamp(uHeadlightMode,0.0,1.0);\n"
            + "    float high=clamp(uHeadlightMode-1.0,0.0,1.0);\n"
            + "    float isUpper=step(0.74,vWorld.y);\n"
            + "    float isLower=1.0-step(0.46,vWorld.y);\n"
            + "    float isMid=(1.0-isUpper)*(1.0-isLower);\n"
            + "    vec3 drlCol=vec3(1.10,1.16,1.22)*low*(1.0+high*0.35);\n"
            + "    vec3 midCol=mix(vec3(1.05,1.02,0.92)*low,vec3(1.55,1.88,2.45),high);\n"
            + "    vec3 fogCol=vec3(1.45,1.72,2.20)*high;\n"
            + "    emitCol=drlCol*isUpper+midCol*isMid+fogCol*isLower;\n"
            + "  }\n"
            + "  vec3 c=(diff+specBase+flakeSpec)*(1.0-coatAmt*0.65)+coat+vec3(coatSpec)+emitCol;\n"
            + "  c=aces(c*uExposure);\n"
            + "  c=pow(c,vec3(1.0/2.2));\n"
            // 半透明玻璃（uAlpha < 1.0）：车窗深熏黑(0.70)，灯罩清澈(0.20)，掠射角自然加深；
            // 物理上表层镜面反射直接叠加在透射之上，控制适度强度避免暗夜模式下发白发雾。
            + "  if(uAlpha<0.99){\n"
            + "    float glassF=mix(0.05,0.65,pow(1.0-nv,3.6));\n"
            + "    vec3 glassRefl=aces((coatEnv*glassF*uMat.w*0.24+vec3(coatSpec*0.75))*specAo*uExposure);\n"
            + "    glassRefl=pow(glassRefl,vec3(1.0/2.2));\n"
            + "    float a=clamp(mix(uAlpha,0.92,pow(1.0-nv,2.4)),0.16,0.92);\n"
            + "    if(uMirror>0.5)a*=0.11*exp(vWorld.y*7.5);\n"
            + "    gl_FragColor=vec4(clamp(c*a+glassRefl*(1.0-a*0.55),0.0,1.0),a);\n"
            + "  }else{\n"
            + "    float a=1.0;\n"
            + "    if(uMirror>0.5)a*=0.11*exp(vWorld.y*7.5);\n"
            + "    gl_FragColor=vec4(c*a,a);\n"
            + "  }\n"
            + "}\n";

    static final String FLOOR_VERTEX = ""
            + "attribute vec2 aPos;\n"
            + "uniform mat4 uViewProj;\n"
            + "uniform float uRadius;\n"
            + "varying vec2 vP;\n"
            + "void main(){vP=aPos*uRadius;gl_Position=uViewProj*vec4(vP.x,0.0,vP.y,1.0);}\n";

    /** 纯粹的自然车底接地阴影 + 前大灯远/近光地面光束（uBeam: 0=关, 1=近光, 2=远光）。 */
    static final String FLOOR_FRAGMENT = ""
            + "precision mediump float;\n"
            + "varying vec2 vP;\n"
            + "uniform highp float uRadius;\n"
            + "uniform float uYaw;\n"
            + "uniform vec2 uFoot;\n"
            + "uniform vec3 uAccent;\n"
            + "uniform vec3 uPool;\n"
            + "uniform float uTime;\n"
            + "uniform float uBeam;\n"
            + "void main(){\n"
            + "  float cs=cos(uYaw),sn=sin(uYaw);\n"
            + "  vec2 l=vec2(cs*vP.x-sn*vP.y,sn*vP.x+cs*vP.y);\n"
            // 车底核心实影（扎实贴地，消除悬浮感）
            + "  float core=length(l/(uFoot*vec2(0.88,0.92)));\n"
            + "  float sCore=(1.0-smoothstep(0.30,1.05,core))*0.76;\n"
            // 车底外扩柔和环境漫影
            + "  vec2 off=l-vec2(0.08,-0.06);\n"
            + "  float soft=length(off/(uFoot*vec2(1.22,1.18)));\n"
            + "  float sSoft=(1.0-smoothstep(0.45,1.28,soft))*0.30;\n"
            // 四个轮胎精准接地深接触影（对齐真实轮距 ±0.68m、轴距 ±1.16m）
            + "  vec2 wAbs=abs(l)-vec2(0.68,1.16);\n"
            + "  float wheel=length(wAbs/vec2(0.24,0.34));\n"
            + "  float sWheel=(1.0-smoothstep(0.15,1.10,wheel))*0.82;\n"
            + "  float shadowA=clamp(max(sCore+sSoft,sWheel),0.0,0.92);\n"
            // 车头 (+Z) 远/近光双灯地面光锥：近光短宽柔白，远光长距高亮冷蓝白
            + "  float beamA=0.0;\n"
            + "  vec3 beamCol=vec3(0.0);\n"
            + "  if(uBeam>0.01 && l.y>1.45){\n"
            + "    float zf=l.y-1.72;\n"
            + "    float highAmt=clamp(uBeam-1.0,0.0,1.0);\n"
            + "    float lowAmt=clamp(uBeam,0.0,1.0);\n"
            + "    float reach=mix(1.75,3.60,highAmt);\n"
            + "    float spread=mix(0.56,0.36,highAmt);\n"
            + "    float dxL=abs(l.x-0.60)/(0.26+max(zf,0.0)*spread);\n"
            + "    float dxR=abs(l.x+0.60)/(0.26+max(zf,0.0)*spread);\n"
            + "    float coneL=exp(-dxL*dxL*1.55);\n"
            + "    float coneR=exp(-dxR*dxR*1.55);\n"
            + "    float zFade=smoothstep(-0.18,0.22,zf)*(1.0-smoothstep(0.15,reach,zf));\n"
            + "    float intensity=clamp(coneL+coneR,0.0,1.35)*zFade;\n"
            + "    beamA=clamp(intensity*mix(0.36,0.74,highAmt)*lowAmt,0.0,0.78);\n"
            + "    beamCol=mix(vec3(1.0,0.97,0.90),vec3(0.66,0.84,1.0),highAmt);\n"
            + "  }\n"
            + "  float a=clamp(max(shadowA,beamA),0.0,0.92);\n"
            + "  vec3 rgb=beamCol*beamA*(1.0-shadowA*0.7);\n"
            + "  gl_FragColor=vec4(rgb,a);\n"
            + "}\n";
}
