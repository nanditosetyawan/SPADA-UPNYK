# tools/trace_icons.py
# Mengekstrak kontur vektor presisi (0..100) per komponen objek beserta palet
# gradien alami dari 8 file PNG HD aplikasi (`assets/images/app_icons/*.png`).

import glob
import json
import os
import cv2
import numpy as np

INPUT_DIR = "assets/images/app_icons"
OUTPUT_JSON = "tools/logo_draw_registry.json"
CANVAS_SIZE = 256
MAX_CONTOURS = 18


def bgr_to_hex(bgr):
    b, g, r = [int(np.clip(c, 0, 255)) for c in bgr]
    return f"#{r:02X}{g:02X}{b:02X}"


def contour_to_smooth_svg_path(cnt, scale_x=100.0 / CANVAS_SIZE, scale_y=100.0 / CANVAS_SIZE, closed=True):
    """Konversi poligon kontur ke kurva Quadratic Bezier M/Q/(Z) mulus di ruang 0..100."""
    n = len(cnt)
    if n < 3:
        return ""
    coords = [
        (round(float(p[0][0]) * scale_x, 2), round(float(p[0][1]) * scale_y, 2))
        for p in cnt
    ]
    if closed:
        mx0 = round((coords[-1][0] + coords[0][0]) / 2.0, 2)
        my0 = round((coords[-1][1] + coords[0][1]) / 2.0, 2)
        cmds = [f"M {mx0} {my0}"]
        for i in range(n):
            pc = coords[i]
            pn = coords[(i + 1) % n]
            mx = round((pc[0] + pn[0]) / 2.0, 2)
            my = round((pc[1] + pn[1]) / 2.0, 2)
            cmds.append(f"Q {pc[0]} {pc[1]} {mx} {my}")
        cmds.append("Z")
        return " ".join(cmds)

    cmds = [f"M {coords[0][0]} {coords[0][1]}"]
    for i in range(1, n - 1):
        pc = coords[i]
        pn = coords[i + 1]
        mx = round((pc[0] + pn[0]) / 2.0, 2)
        my = round((pc[1] + pn[1]) / 2.0, 2)
        cmds.append(f"Q {pc[0]} {pc[1]} {mx} {my}")
    cmds.append(f"L {coords[-1][0]} {coords[-1][1]}")
    return " ".join(cmds)


def _contours_too_similar(cnt_a, cnt_b):
    """Buang duplikat dua sisi dari edge Canny tipis yang jarak pusat & ukurannya hampir sama."""
    ra = cv2.boundingRect(cnt_a)
    rb = cv2.boundingRect(cnt_b)
    if ra[2] == 0 or rb[2] == 0:
        return True
    dx = abs((ra[0] + ra[2] / 2.0) - (rb[0] + rb[2] / 2.0))
    dy = abs((ra[1] + ra[3] / 2.0) - (rb[1] + rb[3] / 2.0))
    return dx < 5.0 and dy < 5.0 and abs(ra[2] - rb[2]) < 7.0 and abs(ra[3] - rb[3]) < 7.0


def extract_accent_colors(bgr_img):
    """Ekstrak palet dominan sejati dari PNG (warna primer, sekunder atas, & aksen hangat)."""
    hsv = cv2.cvtColor(bgr_img, cv2.COLOR_BGR2HSV)
    # Warna kuat utama (biru S / aksen tema)
    sat_mask = (hsv[:, :, 1] > 110) & (hsv[:, :, 2] > 80)
    target = bgr_img[sat_mask] if np.count_nonzero(sat_mask) > 50 else bgr_img.reshape(-1, 3)
    target_hsv = hsv[sat_mask] if np.count_nonzero(sat_mask) > 50 else hsv.reshape(-1, 3)
    bins = (target_hsv[:, 0].astype(np.int32) // 10) % 18
    counts = np.bincount(bins, minlength=18)
    best_bin = int(np.argmax(counts))
    primary = bgr_to_hex(np.median(target[bins == best_bin], axis=0))

    # Ambil warna terang sky/teal atas & hangat apricot/gold bawah langsung dari area 'S'
    s_top = bgr_to_hex(np.median(bgr_img[int(CANVAS_SIZE * 0.22):int(CANVAS_SIZE * 0.36), int(CANVAS_SIZE * 0.28):int(CANVAS_SIZE * 0.50)].reshape(-1, 3), axis=0))
    s_bottom = bgr_to_hex(np.median(bgr_img[int(CANVAS_SIZE * 0.56):int(CANVAS_SIZE * 0.72), int(CANVAS_SIZE * 0.52):int(CANVAS_SIZE * 0.70)].reshape(-1, 3), axis=0))
    return primary, [s_top, primary, s_bottom]


def trace_single_png(filepath):
    img = cv2.imread(filepath, cv2.IMREAD_UNCHANGED)
    if img is None:
        return None

    if img.ndim == 2:
        img = cv2.cvtColor(img, cv2.COLOR_GRAY2BGRA)
    elif img.shape[2] == 3:
        alpha = np.full((img.shape[0], img.shape[1], 1), 255, dtype=np.uint8)
        img = np.concatenate([img, alpha], axis=2)

    img = cv2.resize(img, (CANVAS_SIZE, CANVAS_SIZE), interpolation=cv2.INTER_AREA)
    bgr = img[:, :, :3]
    alpha = img[:, :, 3]
    is_boxed = float(np.mean(alpha > 200)) > 0.78

    ys, xs = np.where(alpha > 30)
    inset = (
        {
            "left": round(float(xs.min()) / CANVAS_SIZE, 4),
            "top": round(float(ys.min()) / CANVAS_SIZE, 4),
            "width": round(float(xs.max() - xs.min() + 1) / CANVAS_SIZE, 4),
            "height": round(float(ys.max() - ys.min() + 1) / CANVAS_SIZE, 4),
        }
        if len(xs) > 0
        else {"left": 0.0, "top": 0.0, "width": 1.0, "height": 1.0}
    )

    primary_color, gradient_colors = extract_accent_colors(bgr)

    # Deteksi tepi multi-kanal (BGR + LAB) agar batas lembut antara putih/biru langit,
    # topi natal merah, lentera, ketupat, bulan sabit, maupun lipatan dalam 3D huruf S
    # terekstrak rapi per elemen (tanpa halo blur latar).
    blur = cv2.GaussianBlur(bgr, (3, 3), 0)
    lab = cv2.cvtColor(blur, cv2.COLOR_BGR2LAB)
    is_dark_icon = os.path.basename(filepath).endswith("_dark.png")
    low_t, high_t = (26, 88) if is_dark_icon else (20, 76)

    edge_maps = (
        [cv2.Canny(blur[:, :, c], low_t, high_t) for c in range(3)]
        + [cv2.Canny(lab[:, :, c], low_t, high_t) for c in range(3)]
    )
    edges = edge_maps[0]
    for e in edge_maps[1:]:
        edges = np.maximum(edges, e)

    pad = int(CANVAS_SIZE * 0.025)
    edges[:pad, :] = 0
    edges[-pad:, :] = 0
    edges[:, :pad] = 0
    edges[:, -pad:] = 0

    cnts, _ = cv2.findContours(edges, cv2.RETR_LIST, cv2.CHAIN_APPROX_SIMPLE)
    # Ukur panjang & skor gradien tepi agar ornamen (topi Santa, pohon cemara,
    # lampion, barongsai, ketupat) terekstrak rapi tanpa bintik salju/glare sudut.
    gx = cv2.Sobel(blur, cv2.CV_32F, 1, 0, ksize=3)
    gy = cv2.Sobel(blur, cv2.CV_32F, 0, 1, ksize=3)
    grad_mag = np.max(np.sqrt(gx * gx + gy * gy), axis=2)

    scored = []
    for cnt in cnts:
        peri = cv2.arcLength(cnt, False)
        if peri < CANVAS_SIZE * 0.16:
            continue
        cxs = np.clip(cnt[:, 0, 0], 0, CANVAS_SIZE - 1)
        cys = np.clip(cnt[:, 0, 1], 0, CANVAS_SIZE - 1)
        mean_grad = float(np.mean(grad_mag[cys, cxs]))
        if mean_grad < 22.0 or (peri < CANVAS_SIZE * 0.23 and mean_grad < 95.0):
            continue
        is_closed = (
            float(np.linalg.norm(cnt[0][0].astype(float) - cnt[-1][0].astype(float)))
            < 8.0
        )
        approx = cv2.approxPolyDP(cnt, max(0.8, 0.004 * peri), is_closed)
        if len(approx) >= 3:
            scored.append((peri, approx, is_closed))

    scored.sort(key=lambda item: item[0], reverse=True)
    selected = []
    for _, approx, is_closed in scored:
        if any(_contours_too_similar(approx, prev_a) for prev_a, _ in selected):
            continue
        selected.append((approx, is_closed))
        if len(selected) >= MAX_CONTOURS:
            break

    inner_paths = []
    for approx, is_closed in selected:
        d = contour_to_smooth_svg_path(approx, closed=is_closed)
        if d:
            inner_paths.append(d)

    raw_stem = os.path.splitext(os.path.basename(filepath))[0]
    icon_id = raw_stem[len("app_icon_"):] if raw_stem.startswith("app_icon_") else raw_stem
    return {
        "id": icon_id,
        "assetPath": filepath.replace("\\", "/"),
        "primaryColor": primary_color,
        "gradientColors": gradient_colors,
        "isBoxedIcon": is_boxed,
        "contentInset": inset,
        "innerPaths": inner_paths,
        "useFallbackSweep": len(inner_paths) == 0,
    }


def main():
    png_files = sorted(glob.glob(os.path.join(INPUT_DIR, "*.png")))
    registry = {}
    for f in png_files:
        entry = trace_single_png(f)
        if entry:
            registry[entry["id"]] = entry
            print(
                f"[OK] {entry['id']}: grad={entry['gradientColors']}, "
                f"paths={len(entry['innerPaths'])}"
            )

    os.makedirs(os.path.dirname(OUTPUT_JSON), exist_ok=True)
    with open(OUTPUT_JSON, "w", encoding="utf-8") as out:
        json.dump(registry, out, indent=2)
    print(f"\nSelesai! {len(registry)} icon tersimpan ke {OUTPUT_JSON}")


if __name__ == "__main__":
    main()
