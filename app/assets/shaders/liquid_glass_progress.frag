#version 460 core
#include <flutter/runtime_effect.glsl>

// 液态玻璃底栏音乐进度条（单 Pass FragmentShader）
// u_style:
//   0.0 = A · 棱镜水波 (Prism Wave)
//   1.0 = B · 液态弯月 (Liquid Meniscus Lens，默认)
//   2.0 = C · 水纹焦散 (Caustic Silk Aurora)
//   3.0 = D · 水晶光导 (Crystal Bevel Pipe)

uniform vec2 u_res;
uniform float u_style;
uniform float u_time;
uniform float u_progress;
uniform float u_beamY;
uniform float u_beamTilt;
uniform float u_hue;
uniform float u_pulse;
uniform float u_dark;
uniform vec3 u_accent;

out vec4 fragColor;

float gauss(float x) {
  return exp(-(x * x));
}

float satPow(float base, float e) {
  return pow(max(base, 0.0001), e);
}

vec3 spectrumPalette(float t) {
  vec3 a = vec3(0.55, 0.55, 0.62);
  vec3 b = vec3(0.45, 0.45, 0.38);
  vec3 d = vec3(0.00, 0.28, 0.62);
  return clamp(a + b * cos(6.28318 * (t + d)), 0.0, 1.0);
}

float waveFn(float u, float amp, float t, float shift) {
  float w1 = sin(u * 8.4823 - t * 3.4 + shift);
  float w2 = sin(u * 16.6504 + t * 5.1 + 1.3 + shift * 1.4);
  float w3 = sin(u * 25.4469 - t * 7.2 + 2.6 - shift);
  float taper = 0.45 + 0.55 * sin(u * 3.14159);
  return amp * taper * (w1 * 0.54 + w2 * 0.31 + w3 * 0.15);
}

float waveDeriv(float u, float amp, float t) {
  float d1 = 8.4823 * cos(u * 8.4823 - t * 3.4);
  float d2 = 16.6504 * cos(u * 16.6504 + t * 5.1 + 1.3);
  float d3 = 25.4469 * cos(u * 25.4469 - t * 7.2 + 2.6);
  float taper = 0.45 + 0.55 * sin(u * 3.14159);
  return amp * taper * (d1 * 0.54 + d2 * 0.31 + d3 * 0.15);
}

vec4 finalizePremul(vec3 col, float alpha) {
  float a = clamp(max(alpha, max(col.r, max(col.g, col.b))), 0.0, 1.0);
  vec3 rgb = clamp(col, vec3(0.0), vec3(a));
  return vec4(rgb, a);
}

// Style A (0.0): Prism Wave
vec4 renderPrismWave(vec2 p, float w, float h, float u, float p_val) {
  float fillW = p_val * w;
  float endEnv = satPow(clamp(sin(p_val * 3.14159), 0.0, 1.0), 0.55);
  float amp = min(5.8 * (h / 68.0), fillW * 0.35) * endEnv;
  float xMain = clamp(fillW + waveFn(u, amp, u_time, 0.0), 0.0, w);
  float xSub =
      clamp(fillW - 4.5 * endEnv + waveFn(u, amp * 0.82, u_time, 1.35), 0.0, w);
  float maskMain = smoothstep(xMain + 1.1, xMain - 1.1, p.x);
  float maskSub = smoothstep(xSub + 1.2, xSub - 1.2, p.x);
  vec3 brightAccent = mix(u_accent, vec3(1.0), 0.24);
  float darkMix = u_dark;

  vec3 col = vec3(0.0);
  float xNorm = clamp(p.x / max(fillW, 1.0), 0.0, 1.0);
  vec3 bodyTint = mix(u_accent, brightAccent, smoothstep(0.55, 1.0, xNorm));
  float bodyA = mix(mix(0.06, 0.075, darkMix), mix(0.22, 0.29, darkMix),
                    satPow(xNorm, 1.15));
  float topSpec = gauss(u / 0.14) * mix(0.32, 0.16, darkMix);
  float botSpec = gauss((1.0 - u) / 0.15) * mix(0.09, 0.11, darkMix);
  vec3 waterRgb =
      bodyTint * bodyA + vec3(1.0) * topSpec + brightAccent * botSpec;
  float waterA =
      clamp(bodyA + topSpec * 0.7 + botSpec * 0.5, 0.0, 0.92) * maskMain;
  if (amp > 0.3) {
    col += mix(u_accent, vec3(1.0), 0.28) * mix(0.06, 0.08, darkMix) * maskSub;
  }
  col += waterRgb * maskMain;
  float alpha = clamp(
      waterA + mix(0.05, 0.07, darkMix) * maskSub * (1.0 - maskMain), 0.0, 1.0);

  float beamActive =
      smoothstep(8.0, 22.0, fillW) * (1.0 - smoothstep(0.985, 0.999, p_val));
  if (beamActive > 0.01) {
    float by = clamp(u_beamY, 0.12, 0.88);
    float hitY = h * by;
    float hitX = clamp(fillW + waveFn(by, amp, u_time, 0.0), 2.0, w);
    float srcX = hitX - min(fillW * 0.88, 120.0);
    float srcY = clamp(hitY + u_beamTilt * 44.0, -6.0, h + 6.0);
    vec2 hitPt = vec2(hitX, hitY);
    vec2 srcPt = vec2(srcX, srcY);
    vec2 diffBeam = hitPt - srcPt;
    float beamLen = max(length(diffBeam), 1.0);
    vec2 beamDir = diffBeam / beamLen;
    vec2 rel = p - srcPt;
    float tAlong = clamp(dot(rel, beamDir) / beamLen, 0.0, 1.0);
    float perp = abs(rel.x * (-beamDir.y) + rel.y * beamDir.x);
    float beamShape = gauss(perp / mix(12.5, 2.8, tAlong)) *
                      smoothstep(0.0, 0.18, tAlong) *
                      smoothstep(1.05, 0.95, tAlong);
    float coreLine = gauss(perp / 1.35) * smoothstep(0.25, 0.85, tAlong) *
                     smoothstep(1.03, 0.96, tAlong);
    float beamI = (beamShape * mix(0.16, 0.22, darkMix) +
                   coreLine * mix(0.45, 0.36, darkMix)) *
                  u_pulse * beamActive * maskMain;
    col += vec3(0.92, 0.98, 1.0) * beamI;
    alpha = max(alpha, beamI * 0.85);

    float dxDy = waveDeriv(by, amp, u_time) / max(h, 1.0);
    float nAngle = clamp(-dxDy * 0.85 + u_beamTilt * 0.35, -0.52, 0.52);
    vec2 dToP = p - hitPt;
    float distR = length(dToP);
    float ang = distR > 0.001
        ? (mod(atan(dToP.y, dToP.x) - nAngle + 3.14159, 6.28318) - 3.14159)
        : 0.0;
    float fwd = smoothstep(-0.62, -0.35, ang) * smoothstep(0.62, 0.35, ang) *
                smoothstep(xMain - 2.0, xMain + 2.0, p.x);
    float radialFade =
        exp(-distR / (58.0 * (0.85 + 0.15 * sin(u_time * 2.1 + ang * 4.0)))) *
        smoothstep(0.0, 3.0, distR);
    float caustics =
        0.62 + 0.38 * sin(ang * 14.0 + sin(u_time * 2.8 + ang * 5.0) * 1.4);
    vec3 prismCol = mix(spectrumPalette(u_hue + (ang / 1.15) * 0.85 + 0.5),
                        vec3(1.0), 0.26 * exp(-distR / 14.0));
    float prismA = fwd * radialFade * caustics * mix(0.38, 0.44, darkMix) *
                   u_pulse * endEnv * beamActive;
    col += prismCol * prismA;
    alpha = clamp(alpha + prismA * 0.72, 0.0, 1.0);

    float rimDist = abs(p.x - xMain);
    float rimBase = gauss(rimDist / 1.15);
    col += mix(u_accent, vec3(1.0), mix(0.76, 0.58, darkMix)) * rimBase *
           mix(0.64, 0.48, darkMix);
    alpha = max(alpha, rimBase * mix(0.64, 0.48, darkMix));

    float crestR = gauss(rimDist / 1.9) * gauss((p.y - hitY) / 28.0) *
                   u_pulse * beamActive;
    col += mix(spectrumPalette(u_hue + (p.y - hitY) / 52.0), vec3(1.0),
               exp(-abs(p.y - hitY) / 9.0) * 0.85) *
           crestR * 0.92;
    alpha = clamp(alpha + crestR * 0.75, 0.0, 1.0);

    float glint = gauss(distR / (11.0 * (0.85 + 0.15 * u_pulse) * 0.46));
    col += mix(spectrumPalette(u_hue + 0.35), vec3(1.0),
               smoothstep(0.15, 0.85, glint)) *
           glint * mix(0.92, 0.88, darkMix) * endEnv * beamActive;
    alpha = clamp(alpha + glint * 0.60 * endEnv * beamActive, 0.0, 1.0);
  }
  return finalizePremul(col, alpha);
}

// Style B (1.0): Liquid Meniscus Lens
vec4 renderMeniscusLens(vec2 p, float w, float h, float u, float p_val) {
  float fillW = p_val * w;
  float endEnv = satPow(clamp(sin(p_val * 3.14159), 0.0, 1.0), 0.50);
  float bulge = (4.0 * u * (1.0 - u) - 0.5) * 6.5 * endEnv;
  float microBreath = sin(u * 6.283 + u_time * 1.6) * 0.9 * endEnv;
  float xEdge = clamp(fillW + bulge + microBreath, 0.0, w);
  float mask = smoothstep(xEdge + 1.2, xEdge - 1.2, p.x);

  float xNorm = clamp(p.x / max(fillW, 1.0), 0.0, 1.0);
  vec3 bright = mix(u_accent, vec3(1.0), 0.35);

  float baseA = mix(mix(0.08, 0.09, u_dark), mix(0.24, 0.28, u_dark),
                    smoothstep(0.0, 1.0, xNorm));
  vec3 baseCol = mix(u_accent, bright, xNorm * 0.7);

  float edgeY = min(u, 1.0 - u);
  float fresnel = gauss(edgeY / 0.085);
  float specTop = gauss(u / 0.11) * mix(0.55, 0.28, u_dark);
  float specBot = gauss((1.0 - u) / 0.13) * mix(0.20, 0.14, u_dark);

  vec3 dispCol = mix(vec3(0.30, 0.90, 1.0), vec3(0.75, 0.55, 1.0), u);
  vec3 bodyCol = baseCol * baseA + vec3(1.0) * (specTop + fresnel * 0.14) +
                 mix(bright, dispCol, 0.4) * specBot;

  float sweepX = fract(u_time * 0.22) * (fillW + 180.0) - 90.0;
  float diag = (p.x - sweepX) * 0.85 + (p.y - h * 0.5) * 0.55;
  float sheen = gauss(diag / 26.0) * mix(0.22, 0.13, u_dark) *
                smoothstep(20.0, 60.0, fillW);
  bodyCol += vec3(1.0) * sheen;

  float bodyAlpha = clamp(
      baseA + specTop * 0.65 + specBot * 0.45 + sheen * 0.6, 0.0, 0.90) * mask;

  float distE = abs(p.x - xEdge);
  float rim = gauss(distE / 1.4);
  float innerRimGlow = gauss(max(0.0, xEdge - p.x) / 14.0) *
                       mix(0.22, 0.28, u_dark) * mask;
  float outerHalo =
      gauss(max(0.0, p.x - xEdge) / 11.0) * (1.0 - mask) * 0.24 * endEnv;

  float beadY = h * (0.5 + 0.30 * sin(u_time * 1.1));
  float bead = gauss((p.y - beadY) / 15.0) * gauss(distE / 2.2);

  vec3 meniscusTint = mix(bright, vec3(1.0), 0.55 + 0.35 * rim);
  vec3 col = bodyCol * mask +
             bright * innerRimGlow +
             mix(u_accent, dispCol, 0.5) * outerHalo +
             meniscusTint * (rim * mix(0.70, 0.56, u_dark)) +
             vec3(1.0) * bead * 0.65;

  float alpha = clamp(bodyAlpha + rim * 0.68 + outerHalo + bead * 0.5, 0.0, 1.0);
  return finalizePremul(col, alpha);
}

// Style C (2.0): Caustic Silk Aurora Glass
vec4 renderCausticSilk(vec2 p, float w, float h, float u, float p_val) {
  float fillW = p_val * w;
  float endEnv = satPow(clamp(sin(p_val * 3.14159), 0.0, 1.0), 0.55);
  float amp = min(4.2 * (h / 68.0), fillW * 0.28) * endEnv;
  float xMain = clamp(
      fillW + sin(u * 5.2 - u_time * 2.1) * amp * 0.65 +
          sin(u * 10.5 + u_time * 3.1) * amp * 0.35,
      0.0, w);
  float mask = smoothstep(xMain + 1.4, xMain - 1.4, p.x);

  float xNorm = clamp(p.x / max(fillW, 1.0), 0.0, 1.0);
  vec3 colA = u_accent;
  vec3 colB = spectrumPalette(u_hue + 0.14);

  float bodyA = mix(mix(0.07, 0.08, u_dark), mix(0.20, 0.25, u_dark), xNorm);
  vec3 waterBase = mix(colA, colB, 0.35 * xNorm) * bodyA;

  float y1 = 0.5 + 0.24 * sin(p.x * 0.018 - u_time * 1.4);
  float y2 = 0.5 - 0.22 * sin(p.x * 0.024 + u_time * 1.1 + 1.6);
  float silk1 = gauss((u - y1) / 0.14);
  float silk2 = gauss((u - y2) / 0.17);
  float xFade = smoothstep(0.0, 0.85, xNorm);

  vec3 silkCol1 =
      mix(colA, vec3(1.0), 0.35) * silk1 * mix(0.26, 0.22, u_dark);
  vec3 silkCol2 =
      mix(colB, vec3(1.0), 0.28) * silk2 * mix(0.22, 0.18, u_dark);

  float topGlass = gauss(u / 0.10) * mix(0.32, 0.15, u_dark);
  vec3 waterRgb = waterBase + (silkCol1 + silkCol2) * (0.45 + 0.55 * xFade) +
                  vec3(1.0) * topGlass;
  float waterAlpha =
      clamp(bodyA + (silk1 + silk2) * 0.16 + topGlass * 0.5, 0.0, 0.90) * mask;

  float distE = abs(p.x - xMain);
  float softGlow = gauss(distE / 14.0) * mix(0.24, 0.30, u_dark) * endEnv;
  float rim = gauss(distE / 1.5);
  vec3 rimCol = mix(mix(colA, colB, u), vec3(1.0), 0.65);

  vec3 col = waterRgb * mask +
             rimCol * (softGlow + rim * mix(0.75, 0.62, u_dark));
  float alpha = clamp(waterAlpha + softGlow * 0.65 + rim * 0.72, 0.0, 1.0);
  return finalizePremul(col, alpha);
}

// Style D (3.0): Crystal Bevel Pipe
vec4 renderCrystalBevel(vec2 p, float w, float h, float u, float p_val) {
  float fillW = p_val * w;
  float endEnv = satPow(clamp(sin(p_val * 3.14159), 0.0, 1.0), 0.45);
  float xEdge = clamp(fillW, 0.0, w);
  float mask = smoothstep(xEdge + 1.0, xEdge - 1.0, p.x);

  float xNorm = clamp(p.x / max(fillW, 1.0), 0.0, 1.0);
  vec3 bright = mix(u_accent, vec3(1.0), 0.28);

  float fillA = mix(mix(0.055, 0.065, u_dark), mix(0.19, 0.23, u_dark),
                    satPow(xNorm, 1.3));
  vec3 fillCol = mix(u_accent, bright, xNorm * 0.5) * fillA;

  float bevelTop = gauss((u - 0.04) / 0.045) * mix(0.45, 0.22, u_dark);
  float bevelBot = gauss((0.96 - u) / 0.045) * mix(0.14, 0.12, u_dark);
  float midGlass = smoothstep(0.55, 0.0, u) * mix(0.08, 0.04, u_dark);

  vec3 crystalRgb =
      fillCol + vec3(1.0) * (bevelTop + midGlass) + bright * bevelBot;
  float crystalA =
      clamp(fillA + bevelTop * 0.65 + bevelBot * 0.45, 0.0, 0.88) * mask;

  float distE = abs(p.x - xEdge);
  float vertFade = 0.25 + 0.75 * sin(u * 3.14159);
  float coreBlade = gauss(distE / 1.35) * vertFade;
  float bladeBloom = gauss(distE / 12.0) * vertFade *
                     mix(0.28, 0.34, u_dark) * endEnv;
  float breath = 0.86 + 0.14 * sin(u_time * 2.4);

  vec3 bladeCol = mix(bright, vec3(1.0), 0.62);
  vec3 col = crystalRgb * mask + bright * bladeBloom * breath +
             bladeCol * coreBlade * breath * mix(0.88, 0.78, u_dark);
  float alpha = clamp(
      crystalA + (bladeBloom * 0.65 + coreBlade * 0.80) * breath, 0.0, 1.0);
  return finalizePremul(col, alpha);
}

void main() {
  float p_val = clamp(u_progress, 0.0, 1.0);
  if (p_val <= 0.001) {
    fragColor = vec4(0.0);
    return;
  }
  vec2 p = FlutterFragCoord().xy;
  float w = max(u_res.x, 1.0);
  float h = max(u_res.y, 1.0);
  float u = clamp(p.y / h, 0.0, 1.0);

  if (u_style < 0.5) {
    fragColor = renderPrismWave(p, w, h, u, p_val);
  } else if (u_style < 1.5) {
    fragColor = renderMeniscusLens(p, w, h, u, p_val);
  } else if (u_style < 2.5) {
    fragColor = renderCausticSilk(p, w, h, u, p_val);
  } else {
    fragColor = renderCrystalBevel(p, w, h, u, p_val);
  }
}
