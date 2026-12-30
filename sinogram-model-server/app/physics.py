"""
Physics-aware sinogram preprocessing, automatic mask detection,
360-deg/180-deg periodic interpolation, and 180-deg Radon conjugate alignment.
"""
import os
os.environ["OPENCV_LOG_LEVEL"] = "SILENT"

import numpy as np
import cv2
import tifffile


def read_tiff_u16(path: str) -> np.ndarray:
    """Read a 2D grayscale TIFF (supports uncompressed and LZW) as uint16/float."""
    arr = cv2.imread(str(path), cv2.IMREAD_UNCHANGED)
    if arr is None:
        arr = tifffile.imread(str(path))
    if arr.ndim == 3:
        arr = arr[:, :, 0]
    return arr


def save_tiff_u16(path: str, arr: np.ndarray) -> None:
    """Save a 2D array as lossless 16-bit uint16 TIFF."""
    arr_u16 = np.clip(np.rint(arr), 0, 65535).astype(np.uint16)
    tifffile.imwrite(str(path), arr_u16)


def detect_missing_rows(arr: np.ndarray, std_ratio_tol: float = 1e-4) -> np.ndarray:
    """
    Detect valid (observed) vs missing (constant stripe) projection rows.
    Returns bool array of shape (H,) where True = observed, False = missing.
    """
    arr_f = arr.astype(np.float64)
    row_std = arr_f.std(axis=1)
    dyn = max(float(arr_f.max() - arr_f.min()), 1.0)
    tol = max(1e-3, std_ratio_tol * dyn)
    return row_std > tol


def normalize_sinogram(arr: np.ndarray, valid_mask: np.ndarray, min_span: float = 4096.0):
    """
    Robust per-sinogram affine normalization + auto-polarity standardization
    (always bright background / dark object inside the network).

    Returns:
        arr_norm (H, W) float32
        meta dict with exact lossless inverse parameters
    """
    arr_f = arr.astype(np.float32)
    obs = arr_f[valid_mask] if valid_mask.any() else arr_f
    H, W = arr_f.shape

    # Determine polarity from observed edge columns vs interior columns
    edge_vals = np.concatenate([obs[:, 0], obs[:, -1]])
    c0, c1 = max(1, W // 4), min(W - 1, 3 * W // 4)
    center_vals = obs[:, c0:c1] if c1 > c0 else obs
    edge_med = float(np.median(edge_vals))
    center_med = float(np.median(center_vals))

    # Bright background = transmission mode; Dark background = inverted/attenuation mode
    inverted = (edge_med + 1e-3) < center_med
    if inverted:
        inv_ref = 65535.0 if arr.dtype == np.uint16 else float(obs.max())
        work = inv_ref - arr_f
        obs_work = work[valid_mask] if valid_mask.any() else work
    else:
        inv_ref = 0.0
        work = arr_f
        obs_work = obs

    v_min = float(obs_work.min())
    v_max = float(obs_work.max())
    span = max(v_max - v_min, float(min_span))
    arr_norm = (work - v_min) / span

    meta = {
        "inverted": bool(inverted),
        "inv_ref": float(inv_ref),
        "v_min": float(v_min),
        "span": float(span),
        "orig_dtype": str(arr.dtype),
    }
    return arr_norm.astype(np.float32), meta


def denormalize_sinogram(arr_norm: np.ndarray, meta: dict) -> np.ndarray:
    """Exact inverse of normalize_sinogram back to original scale & polarity."""
    work = arr_norm.astype(np.float64) * meta["span"] + meta["v_min"]
    if meta["inverted"]:
        out = meta["inv_ref"] - work
    else:
        out = work
    if meta["orig_dtype"] == "uint16":
        return np.clip(out, 0.0, 65535.0)
    return out


def normalize_with_meta(arr: np.ndarray, meta: dict) -> np.ndarray:
    """Normalize target GT using the EXACT input meta parameters (for training loss)."""
    arr_f = arr.astype(np.float32)
    work = (meta["inv_ref"] - arr_f) if meta["inverted"] else arr_f
    return ((work - meta["v_min"]) / meta["span"]).astype(np.float32)


def detect_scan_mode(arr_norm: np.ndarray, valid_mask: np.ndarray) -> str:
    """
    Auto-detect 360-deg periodic vs 180-deg flip-periodic scan when top & bottom
    rows are observed. Defaults to '360' when ambiguous.
    """
    H = arr_norm.shape[0]
    if H < 8:
        return "360"
    obs_idx = np.where(valid_mask)[0]
    if len(obs_idx) < 4:
        return "360"
    if obs_idx[0] <= 2 and obs_idx[-1] >= H - 3:
        r0 = arr_norm[obs_idx[0]]
        r1 = arr_norm[obs_idx[-1]]
        if r0.std() > 1e-4 and r1.std() > 1e-4:
            c360 = float(np.corrcoef(r0, r1)[0, 1])
            c180 = float(np.corrcoef(r0, r1[::-1])[0, 1])
            if c180 > c360 + 0.15 and c180 > 0.85:
                return "180"
    return "360"


def periodic_linear_interp_1d(
    arr_norm: np.ndarray, valid_mask: np.ndarray, scan_mode: str = "360"
) -> np.ndarray:
    """
    Fast vectorized angular 1D linear interpolation along axis 0 with exact
    360-deg periodic wrap-around (or 180-deg horizontal-flip wrap-around).
    Observed rows are preserved bit-for-bit.
    """
    H, W = arr_norm.shape
    if valid_mask.all():
        return arr_norm.copy()
    obs_idx = np.where(valid_mask)[0]
    if len(obs_idx) == 0:
        return arr_norm.copy()
    if len(obs_idx) == 1:
        return np.repeat(arr_norm[obs_idx[0] : obs_idx[0] + 1], H, axis=0)

    # Period: odd endpoint-duplicated scans (e.g., 361, 61, 73) wrap with period H-1
    # Even scans (e.g., 180, 90, 48, 45) wrap with period H
    period = (H - 1) if (H in (361, 181, 61, 73)) else H

    obs_y = obs_idx.astype(np.float32)
    obs_v = arr_norm[obs_idx]  # (K, W)

    if scan_mode == "180":
        # 180-deg flip-periodic boundary: row(-k) ≈ flip(row(H - k))
        y_ext = np.concatenate([obs_y - period, obs_y, obs_y + period])
        v_ext = np.concatenate([obs_v[:, ::-1], obs_v, obs_v[:, ::-1]], axis=0)
    else:
        y_ext = np.concatenate([obs_y - period, obs_y, obs_y + period])
        v_ext = np.concatenate([obs_v, obs_v, obs_v], axis=0)

    # Sort & deduplicate if period == H - 1 and both 0 and H-1 are observed
    order = np.argsort(y_ext, kind="mergesort")
    y_ext = y_ext[order]
    v_ext = v_ext[order]
    keep = np.concatenate([[True], np.diff(y_ext) > 1e-5])
    y_ext = y_ext[keep]
    v_ext = v_ext[keep]

    # Vectorized linear interpolation over all W columns simultaneously
    y_all = np.arange(H, dtype=np.float32)
    idx_hi = np.searchsorted(y_ext, y_all, side="right")
    idx_hi = np.clip(idx_hi, 1, len(y_ext) - 1)
    idx_lo = idx_hi - 1

    y_lo = y_ext[idx_lo]
    y_hi = y_ext[idx_hi]
    alpha = ((y_all - y_lo) / np.maximum(y_hi - y_lo, 1e-6))[:, None]

    pred = (1.0 - alpha) * v_ext[idx_lo] + alpha * v_ext[idx_hi]
    pred[valid_mask] = arr_norm[valid_mask]
    return pred.astype(np.float32)


def _shift_horizontal_edge(arr: np.ndarray, shift: int) -> np.ndarray:
    """Shift 2D array horizontally by integer `shift` with edge replication (no wrap)."""
    if shift == 0:
        return arr
    H, W = arr.shape
    out = np.empty_like(arr)
    if shift > 0:
        s = min(shift, W - 1)
        out[:, :s] = arr[:, 0:1]
        out[:, s:] = arr[:, : W - s]
    else:
        s = min(-shift, W - 1)
        out[:, W - s :] = arr[:, -1:]
        out[:, : W - s] = arr[:, s:]
    return out


def compute_conjugate_180(
    arr_norm: np.ndarray,
    valid_mask: np.ndarray,
    x_init: np.ndarray,
    scan_mode: str = "360",
    max_shift: int = 8,
):
    """
    Compute 180-deg conjugate Radon twin channel:
        X_conj[y, s] ≈ arr_norm[(y + H//2) % H, W - 1 - s + shift]
    Estimates center-of-rotation horizontal shift `shift` from observed conjugate pairs
    (falling back to center-of-attenuation symmetry if no observed pairs overlap).
    """
    H, W = arr_norm.shape
    if scan_mode == "180" or H < 8:
        return x_init.copy(), np.zeros((H, W), dtype=np.float32)

    half = H // 2
    idx_opp = (np.arange(H) + half) % H
    m_opp = valid_mask[idx_opp]

    # Candidate flipped array
    opp_arr = arr_norm[idx_opp, ::-1]
    both = valid_mask & m_opp

    best_shift = 0
    margin = min(max_shift, W // 6)
    if both.sum() >= 2:
        a_ref = arr_norm[both, margin : W - margin] if margin > 0 else arr_norm[both]
        b_raw = opp_arr[both]
        best_err = float("inf")
        for sh in range(-max_shift, max_shift + 1):
            b_sh = _shift_horizontal_edge(b_raw, sh)
            b_crop = b_sh[:, margin : W - margin] if margin > 0 else b_sh
            err = float(np.mean(np.abs(a_ref - b_crop)))
            if err < best_err:
                best_err = err
                best_shift = sh
    else:
        # Estimate COR offset from horizontal center-of-mass of (1 - x_init)
        weights = np.clip(1.0 - x_init[valid_mask], 0.0, 2.0)
        wsum = float(weights.sum())
        if wsum > 1e-4:
            xs = np.arange(W, dtype=np.float32)[None, :]
            com = float((weights * xs).sum() / wsum)
            # Mirror center should map (W-1-com) + shift = com -> shift = 2*com - (W-1)
            est = int(np.rint(2.0 * com - (W - 1)))
            best_shift = int(np.clip(est, -max_shift, max_shift))

    x_conj_raw = _shift_horizontal_edge(opp_arr, best_shift)
    x_conj = np.where(m_opp[:, None], x_conj_raw, x_init).astype(np.float32)
    m_conj = np.broadcast_to(m_opp[:, None].astype(np.float32), (H, W)).copy()
    return x_conj, m_conj


def compute_circular_gap_distance(valid_mask: np.ndarray, scan_mode: str = "360") -> np.ndarray:
    """
    Compute angular distance from each row to nearest observed row,
    normalized to [0, 1] by max(H / 2, 1).
    """
    H = len(valid_mask)
    obs = np.where(valid_mask)[0]
    if len(obs) == 0:
        return np.ones((H,), dtype=np.float32)
    if len(obs) == H:
        return np.zeros((H,), dtype=np.float32)
    y = np.arange(H)[:, None]
    d = np.abs(y - obs[None, :])
    if scan_mode == "360":
        d = np.minimum(d, H - d)
    min_d = d.min(axis=1).astype(np.float32)
    return min_d / max(H * 0.5, 1.0)


def build_physics_features(
    arr_norm: np.ndarray, valid_mask: np.ndarray, scan_mode: str = "360"
) -> np.ndarray:
    """
    Build 6-channel physics-guided input tensor of shape (6, H, W):
        0: X_init  (360/180 periodic 1D linear interpolation; exact on observed rows)
        1: M       (binary valid-row mask: 1=observed, 0=missing)
        2: X_conj  (180-deg Radon conjugate aligned twin view)
        3: M_conj  (binary mask indicating where X_conj has a true observed twin)
        4: D_gap   (normalized circular angular distance to nearest observed row)
        5: Coord_s (normalized detector coordinate s in [-1, 1])
    """
    H, W = arr_norm.shape
    x_init = periodic_linear_interp_1d(arr_norm, valid_mask, scan_mode=scan_mode)
    m_2d = np.broadcast_to(valid_mask[:, None].astype(np.float32), (H, W)).copy()
    x_conj, m_conj = compute_conjugate_180(arr_norm, valid_mask, x_init, scan_mode=scan_mode)
    d_gap = np.broadcast_to(
        compute_circular_gap_distance(valid_mask, scan_mode=scan_mode)[:, None], (H, W)
    ).copy()
    coord_s = np.broadcast_to(
        np.linspace(-1.0, 1.0, W, dtype=np.float32)[None, :], (H, W)
    ).copy()
    return np.stack([x_init, m_2d, x_conj, m_conj, d_gap, coord_s], axis=0).astype(np.float32)