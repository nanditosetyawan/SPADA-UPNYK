#version 460 core

#include <flutter/runtime_effect.glsl>

// Uniforms wajib selaras urutan slot float di SpadaPortalBannerCard:
// [0..1]   uSize       : lebar & tinggi zona warna atas (0..colorZoneBottom)
// [2]      uPhase      : fase loop mulus [0.0..1.0] (siklus 54 detik)
// [3]      uPress      : intensitas sentuhan [0.0..1.0]
// [4]      uTouchX     : posisi horizontal sentuhan ternormalisasi [0.0..1.0]
// [5..7]   uBase       : AppColors.portalTopBase
// [8..10]  uSky        : AppColors.portalWashSky (biru muda)
// [11..13] uPeriwinkle : AppColors.portalWashPeriwinkle (biru)
// [14..16] uApricot    : AppColors.portalWashApricot (oren hangat - 1 aksen utama)
// [17..19] uTouchGlow  : AppColors.portalWashBlueGlow
// [20..22] uSurface    : AppColors.surfaceCard (#FFFFFF)
uniform vec2 uSize;
uniform float uPhase;
uniform float uPress;
uniform float uTouchX;
uniform vec3 uBase;
uniform vec3 uSky;
uniform vec3 uPeriwinkle;
uniform vec3 uApricot;
uniform vec3 uTouchGlow;
uniform vec3 uSurface;

out vec4 fragColor;

const float TWO_PI = 6.28318530718;

// ---- OKLab: pencampuran perseptual konstan-luminans (anti keruh/abu-abu) ----
vec3 srgbToLinear(vec3 c) {
  return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

vec3 linearToSrgb(vec3 c) {
  c = clamp(c, 0.0, 1.0);
  return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

vec3 toOklab(vec3 srgb) {
  vec3 c = srgbToLinear(srgb);
  float l = 0.4122214708 * c.r + 0.5363325363 * c.g + 0.0514459929 * c.b;
  float m = 0.2119034982 * c.r + 0.6806995451 * c.g + 0.1073969566 * c.b;
  float s = 0.0883024619 * c.r + 0.2817188376 * c.g + 0.6299787005 * c.b;
  float l_ = pow(max(l, 1e-6), 1.0 / 3.0);
  float m_ = pow(max(m, 1e-6), 1.0 / 3.0);
  float s_ = pow(max(s, 1e-6), 1.0 / 3.0);
  return vec3(
    0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
    1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
    0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
  );
}

vec3 fromOklab(vec3 lab) {
  float l_ = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z;
  float m_ = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z;
  float s_ = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z;
  float l = l_ * l_ * l_;
  float m = m_ * m_ * m_;
  float s = s_ * s_ * s_;
  vec3 lin = vec3(
     4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
  );
  return linearToSrgb(lin);
}

// Elips Gaussian miring halus (C-tak-hingga tanpa tepi/cincin).
float softBlob(vec2 pos, vec2 center, vec2 radii, float rot) {
  vec2 d = pos - center;
  float cr = cos(rot);
  float sr = sin(rot);
  vec2 r = vec2(d.x * cr + d.y * sr, -d.x * sr + d.y * cr) / max(radii, vec2(0.001));
  return exp(-dot(r, r));
}

// Lintasan penjelajahan LUAS & tak-monoton untuk 1 sorotan oren tunggal:
// memadukan harmonik bulat 1x + 2x + 3x sehingga menjelajahi seluruh lebar
// (x: 0.12..0.89) maupun kedalaman vertikal dari atas hingga turun mendekati
// batas gradasi putih bawah (y: 0.22..0.72) dalam siklus 54 detik.
vec2 orangeWanderPos(float a) {
  float x = 0.50
          + 0.31 * cos(a)
          + 0.13 * sin(2.0 * a + 1.15)
          + 0.045 * cos(3.0 * a - 0.70);
  float y = 0.46
          + 0.17 * sin(2.0 * a + 0.45)
          + 0.09 * cos(a - 0.80)
          + 0.05 * sin(3.0 * a + 1.85);
  return vec2(x, y);
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 uv = clamp(fragCoord / safeSize, 0.0, 1.0);

  // Seluruh harmonik kelipatan bulat dari 2*pi*uPhase -> loop 54 detik 100% seamless.
  float a = uPhase * TWO_PI;

  // 1. Domain Warping cair lembut: melengkungkan batas antar-warna seperti
  //    aliran tinta halus di dalam air sehingga tidak ada bentuk elips kaku.
  vec2 flow = uv + vec2(
    0.055 * sin(uv.y * 3.4 + a + 0.6) + 0.028 * cos(uv.x * 2.6 - 2.0 * a + 1.4),
    0.075 * cos(uv.x * 3.0 - a + 1.1) + 0.032 * sin(uv.y * 2.8 + 2.0 * a - 0.5)
  );

  // 2. Hamparan arus dingin (Biru Muda & Biru Periwinkle) yang luas, sangat
  //    halus, dan terus bernapas/mengalir mandiri di seluruh kanopi.
  vec2 s1Pos = vec2(
    0.34 + 0.26 * sin(a + 0.4) + 0.08 * cos(2.0 * a + 2.1),
    0.26 + 0.14 * cos(2.0 * a + 0.8)
  );
  vec2 s2Pos = vec2(
    0.72 + 0.22 * cos(a + 2.2) - 0.08 * sin(3.0 * a + 0.5),
    0.44 + 0.12 * sin(a - 1.3)
  );
  vec2 p1Pos = vec2(
    0.54 + 0.28 * cos(a + 3.9) + 0.09 * sin(2.0 * a - 0.6),
    0.28 + 0.15 * sin(2.0 * a + 2.4)
  );
  vec2 p2Pos = vec2(
    0.22 + 0.22 * sin(2.0 * a + 1.7) + 0.07 * cos(a + 4.3),
    0.46 + 0.11 * cos(a + 0.9)
  );

  float wSky = softBlob(flow, s1Pos, vec2(0.34, 0.52) * (1.0 + 0.12 * sin(a + 1.0)), 0.30 * sin(a))
             + softBlob(flow, s2Pos, vec2(0.32, 0.48) * (1.0 + 0.11 * cos(2.0 * a)), -0.26 * cos(a));
  float wPeri = softBlob(flow, p1Pos, vec2(0.34, 0.52) * (1.0 + 0.12 * cos(a + 2.1)), -0.32 * sin(a + 0.8))
              + softBlob(flow, p2Pos, vec2(0.30, 0.46) * (1.0 + 0.11 * sin(2.0 * a + 1.2)), 0.28 * cos(2.0 * a));

  vec3 labSky = toOklab(uSky);
  vec3 labPeri = toOklab(uPeriwinkle);
  vec3 labApri = toOklab(uApricot);
  vec3 labBase = toOklab(uBase);

  // Jaga agar biru muda & biru tetap hidup lembut satu sama lain di seluruh
  // kanopi dingin tanpa pinggiran tajam maupun pucat.
  float wSkySharp = pow(max(wSky, 0.0001), 1.55);
  float wPeriSharp = pow(max(wPeri, 0.0001), 1.55);
  const float BG = 0.012;
  vec3 coolLab = (
    labSky * wSkySharp +
    labPeri * wPeriSharp +
    labBase * BG
  ) / (wSkySharp + wPeriSharp + BG);

  // 3. SATU (1) sorotan oren hangat tunggal (one deliberate focal accent):
  //    - Inti hangat tunggal yang menjelajah luas kiri <-> tengah <-> kanan.
  //    - Ekor gradasi super halus di belakang lintasan (selalu menyatu dengan
  //      inti, tidak pernah terpisah menjadi 2 titik oren).
  vec2 oCenter = orangeWanderPos(a);
  vec2 oTrail = orangeWanderPos(a - 0.24);
  float oBreath = 1.0 + 0.14 * sin(2.0 * a + 0.7) + 0.06 * cos(3.0 * a - 1.1);
  float oRot = 0.34 * sin(a + 0.5) + 0.16 * cos(2.0 * a - 0.4);

  // Inti oren utama (pekat hangat) + selubung gradasi ekstra-lebar menyatu.
  // Gaussian murni (tanpa steepening smoothstep) menjaga transisi ekstra halus.
  float coreField = softBlob(flow, oCenter, vec2(0.26, 0.42) * oBreath, oRot);
  float wakeField = softBlob(flow, oTrail, vec2(0.35, 0.54) * oBreath, oRot * 0.7);

  // Gabungan tunggal monoton: memuncak tepat di 1 inti oren, melandai ekstra
  // lembut ke seluruh tepi gradasi tanpa pernah membentuk puncak kedua.
  float warmMask = clamp(coreField * 1.02 + wakeField * 0.28 * (1.0 - coreField), 0.0, 1.0);

  // Sentuhan tipis periwinkle tepat di pinggiran pertemuan oren <-> biru muda
  // agar gradasi peralihan selalu tampak jernih pastel (tidak keruh).
  float skirt = 4.0 * warmMask * (1.0 - warmMask);
  vec3 bridgedCool = mix(coolLab, labPeri, skirt * 0.28);
  vec3 lab = mix(bridgedCool, labApri, warmMask * 0.96);

  // Cahaya sentuhan lembut menyatu (tanpa tepi) di ruang OKLab.
  if (uPress > 0.001) {
    vec2 d = (uv - vec2(clamp(uTouchX, 0.10, 0.90), 0.34)) / vec2(0.34, 0.60);
    float g = exp(-dot(d, d)) * 0.55 * uPress;
    lab = mix(lab, toOklab(uTouchGlow), g);
  }

  // Peluruhan vertikal ekstra-panjang & mulus di ruang OKLab dengan kurva
  // C2 smootherstep (turunan ke-1 & ke-2 nol di kedua ujung -> bebas garis
  // blur/Mach-band) dari uv.y = 0.30 hingga 0.98 agar warna benar-benar
  // meluruh menyatu tak terlihat ke bidang putih murni (#FFFFFF) di bawah.
  float edgeWave = 0.042 * sin(uv.x * 3.2 + a) + 0.022 * cos(uv.x * 2.1 - a + 0.8);
  float meltStart = 0.38 + edgeWave;
  float tMelt = clamp((uv.y - meltStart) / max(0.99 - meltStart, 0.01), 0.0, 1.0);
  float yFade = tMelt * tMelt * tMelt * (tMelt * (tMelt * 6.0 - 15.0) + 10.0);

  vec3 labSurface = toOklab(uSurface);
  vec3 finalColor = fromOklab(mix(lab, labSurface, yFade));

  // Dithering 1/255 area berwarna untuk mencegah banding 8-bit OLED,
  // berhenti penuh saat sudah menyentuh putih murni (#FFFFFF).
  float dither = fract(sin(dot(fragCoord, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
  finalColor = clamp(finalColor + (dither / 255.0) * (1.0 - yFade), 0.0, 1.0);
  if (yFade >= 0.999) {
    finalColor = uSurface;
  }

  fragColor = vec4(finalColor, 1.0);
}
