#version 460 core

#include <flutter/runtime_effect.glsl>

// Uniforms wajib selaras urutan slot float di SpadaPortalBannerCard:
// [0..1]   uSize       : lebar & tinggi zona warna atas (0..colorZoneBottom)
// [2]      uPhase      : fase loop mulus [0.0..1.0] (siklus 33 detik)
// [3]      uPress      : intensitas sentuhan [0.0..1.0]
// [4]      uTouchX     : posisi horizontal sentuhan ternormalisasi [0.0..1.0]
// [5..7]   uBase       : AppColors.portalTopBase
// [8..10]  uSky        : AppColors.portalWashSky (biru muda)
// [11..13] uPeriwinkle : AppColors.portalWashPeriwinkle (biru)
// [14..16] uApricot    : AppColors.portalWashApricot (oren hangat)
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
const float OFFSET_120 = 2.09439510239;
const float OFFSET_240 = 4.18879020479;

// Medan cairan Gaussian elips berotasi (C-tak-hingga mulus tanpa tepi balok).
float liquidField(vec2 pos, vec2 center, vec2 radii, float rotAngle) {
  vec2 d = pos - center;
  float ca = cos(rotAngle);
  float sa = sin(rotAngle);
  vec2 r = vec2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
  vec2 nd = r / max(radii, vec2(0.001));
  return exp(-dot(nd, nd));
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 uv = clamp(fragCoord / safeSize, 0.0, 1.0);

  // Semua harmonik kelipatan bulat (1x, 2x) dari 2*pi*uPhase -> loop 33 detik
  // 100% seamless tanpa lompatan frame.
  float a = uPhase * TWO_PI;
  float theta = a + 0.5235987756; // +30 deg: ph=0 -> Kiri=Sky, Tengah=Peri, Kanan=Oren

  // 1. Domain Warping 2-tahap: melengkungkan pertemuan antar-warna menjadi
  //    aliran cairan luwes (tidak kaku seperti balok/kereta yang digeser lurus).
  vec2 warp1 = vec2(
    sin(uv.y * 3.8 + a + 0.40) * 0.085 + cos(uv.x * 2.8 - a) * 0.042,
    cos(uv.x * 3.4 - a + 0.90) * 0.115 + sin(uv.y * 2.6 + a * 2.0) * 0.040
  );
  vec2 q = uv + warp1;

  vec2 warp2 = vec2(
    sin(q.y * 5.0 - a * 2.0 + 1.70) * 0.038,
    cos(q.x * 4.5 + a * 2.0 - 0.80) * 0.050
  );
  vec2 fluid = q + warp2;

  // 2. Tiga massa cairan berjarak fase 120 derajat mengelilingi lebar penuh
  //    (Kiri <-> Tengah <-> Kanan) sehingga di SETIAP detik ketiga warna
  //    (Oren, Biru, Biru Muda) selalu hadir pekat, terus berpindah tempat,
  //    dan ukurannya mengembang-mengecil mulus seperti air:
  //
  //    (a) Warm Apricot (Oren): Kanan (ph=0.0) -> Tengah (0.17) -> Kiri (0.33..0.50) -> Tengah (0.67) -> Kanan.
  float apriBreath = 0.5 + 0.5 * sin(a + 0.35);
  vec2 apriCenter = vec2(
    0.50 + 0.40 * cos(theta),
    0.30 + 0.12 * sin(theta)
  );
  vec2 apriRadii = vec2(
    0.26 + 0.16 * apriBreath,
    0.46 + 0.24 * apriBreath
  );
  float fApri = liquidField(fluid, apriCenter, apriRadii, 0.32 * sin(theta));

  //    (b) Sky Blue (Biru Muda): Kiri (ph=0.0..0.17) -> Tengah (0.33) -> Kanan (0.50..0.67) -> Tengah (0.83) -> Kiri.
  float skyBreath = 0.5 + 0.5 * sin(a + OFFSET_120 + 0.35);
  vec2 skyCenter = vec2(
    0.50 + 0.40 * cos(theta + OFFSET_120),
    0.30 + 0.12 * sin(theta + OFFSET_120)
  );
  vec2 skyRadii = vec2(
    0.27 + 0.17 * skyBreath,
    0.48 + 0.24 * skyBreath
  );
  float fSky = liquidField(fluid, skyCenter, skyRadii, -0.30 * cos(theta + OFFSET_120));

  //    (c) Periwinkle (Biru): Tengah (ph=0.0) -> Kanan (0.17..0.33) -> Tengah (0.50) -> Kiri (0.67..0.83) -> Tengah.
  float periBreath = 0.5 + 0.5 * sin(a + OFFSET_240 + 0.35);
  vec2 periCenter = vec2(
    0.50 + 0.40 * cos(theta + OFFSET_240),
    0.30 + 0.12 * sin(theta + OFFSET_240)
  );
  vec2 periRadii = vec2(
    0.26 + 0.16 * periBreath,
    0.46 + 0.24 * periBreath
  );
  float fPeri = liquidField(fluid, periCenter, periRadii, 0.28 * sin(theta + OFFSET_240));

  // 3. Softmax suhu tajam (TEMP = 5.2) TANPA pelunturan putih/pucat:
  //    Inti tiap warna tetap murni 92-98% warna aslinya, sedangkan batas
  //    pertemuan melebur halus mengikuti kontur lengkung domain warping.
  float pSky = fSky * (1.04 + 0.26 * skyBreath);
  float pPeri = fPeri * (1.02 + 0.26 * periBreath);
  float pApri = fApri * (1.06 + 0.28 * apriBreath);

  // Jembatan tipis Periwinkle tepat saat Oren & Biru Muda berpapasan langsung
  // agar perpaduan biru-oren selalu pastel jernih (tidak pernah abu-abu).
  pPeri += sqrt(max(fSky * fApri, 0.0)) * 0.28;

  const float TEMP = 5.2;
  float maxP = max(max(pSky, pPeri), pApri);
  float wBase = 0.015 * exp((0.10 - maxP) * TEMP);
  float wSky = exp((pSky - maxP) * TEMP);
  float wPeri = exp((pPeri - maxP) * TEMP);
  float wApri = exp((pApri - maxP) * TEMP);

  float wTouch = 0.0;
  if (uPress > 0.001) {
    float gTouch = liquidField(
      fluid,
      vec2(clamp(uTouchX, 0.10, 0.90), 0.34),
      vec2(0.28, 0.50),
      0.0
    );
    wTouch = gTouch * 1.10 * uPress;
  }

  float totalW = wBase + wSky + wPeri + wApri + wTouch;
  vec3 liquidColor = (
    uBase * wBase +
    uSky * wSky +
    uPeriwinkle * wPeri +
    uApricot * wApri +
    uTouchGlow * wTouch
  ) / max(totalW, 0.0001);

  // 4. Peluruhan vertikal mulus ke putih murni (#FFFFFF):
  //    65% atas kanopi penuh warna pekat tanpa pelunturan, lalu meluruh mulus
  //    ke #FFFFFF pada y = 0.65..0.97 sehingga bidang teks bawah 100% putih.
  float edgeWave = sin(uv.x * 5.0 + a) * 0.022 + cos(uv.x * 3.0 - a * 2.0) * 0.012;
  float yFade = smoothstep(0.65 + edgeWave, 0.97, uv.y);
  yFade = yFade * yFade * (3.0 - 2.0 * yFade);

  vec3 finalColor = mix(liquidColor, uSurface, yFade);

  // Dithering 1/255 khusus area warna untuk mencegah banding 8-bit OLED,
  // tanpa menyentuh putih murni area teks bawah.
  float dither = fract(sin(dot(fragCoord, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
  finalColor = clamp(finalColor + (dither / 255.0) * (1.0 - yFade), 0.0, 1.0);

  fragColor = vec4(finalColor, 1.0);
}
