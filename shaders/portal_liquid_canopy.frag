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

// Palet SIKLIS 3 warna: Biru Muda -> Biru -> Oren -> (kembali Biru Muda).
// Tiap warna murni di puncaknya (tidak pucat), lalu berpindah ke tetangganya
// lewat smoothstep (kemiringan nol di puncak) sehingga transisi selalu lembut,
// ketiganya berdampingan, tanpa tepi/tabrakan.
vec3 cyclicPalette(float t) {
  float s = fract(t) * 3.0;
  float fl = floor(s);
  float f = s - fl;
  f = f * f * (3.0 - 2.0 * f);
  float idx = mod(fl, 3.0);
  vec3 a = idx < 0.5 ? uSky : (idx < 1.5 ? uPeriwinkle : uApricot);
  vec3 b = idx < 0.5 ? uPeriwinkle : (idx < 1.5 ? uApricot : uSky);
  return mix(a, b, f);
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 uv = clamp(fragCoord / safeSize, 0.0, 1.0);

  // Seluruh harmonik kelipatan bulat dari 2*pi*uPhase -> loop 100% seamless.
  float a = uPhase * TWO_PI;

  // Satu siklus penuh (3 warna) SELALU membentang di lebar kartu, jadi ketiga
  // warna selalu terlihat, saling bersebelahan, dan tidak pernah keluar frame.
  // Lebar tiap warna "bernapas" halus (membesar-mengecil) lewat modulasi
  // kecil + domain warp lembut sehingga terasa seperti cairan mengalir.
  float breathe = 0.05 * sin(a * 2.0 + uv.y * 2.4);
  float warp = 0.060 * sin(uv.y * 3.1 + a)
             + 0.030 * sin(uv.x * 3.6 - a * 2.0 + 1.3)
             + 0.022 * sin((uv.x + uv.y) * 3.0 + a + 0.7);
  float t = uv.x * 0.96 + uv.y * 0.22 + warp + breathe + uPhase;

  vec3 liquidColor = cyclicPalette(t);

  // Cahaya sentuhan lembut menyatu (tanpa tepi).
  if (uPress > 0.001) {
    vec2 d = (uv - vec2(clamp(uTouchX, 0.10, 0.90), 0.34)) / vec2(0.34, 0.60);
    float g = exp(-dot(d, d)) * 0.55 * uPress;
    liquidColor = mix(liquidColor, uTouchGlow, g);
  }

  // Sentuhan sangat tipis warna dasar agar uniform tetap terpakai & kanopi lembut.
  liquidColor = mix(liquidColor, uBase, 0.04);

  // Peluruhan vertikal mulus ke putih murni (#FFFFFF) di bawah kanopi.
  float edgeWave = sin(uv.x * 5.0 + a) * 0.020 + cos(uv.x * 3.0 - a * 2.0) * 0.010;
  float yFade = smoothstep(0.62 + edgeWave, 0.97, uv.y);
  yFade = yFade * yFade * (3.0 - 2.0 * yFade);

  vec3 finalColor = mix(liquidColor, uSurface, yFade);

  // Dithering 1/255 area berwarna untuk mencegah banding 8-bit OLED.
  float dither = fract(sin(dot(fragCoord, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
  finalColor = clamp(finalColor + (dither / 255.0) * (1.0 - yFade), 0.0, 1.0);

  fragColor = vec4(finalColor, 1.0);
}
