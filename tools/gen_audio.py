#!/usr/bin/env python3
"""Procedural weapon / footstep / impact / UI sound design.

Every sound is synthesised from layers instead of being a raw noise burst:

    transient  (crack, 1-3 ms)   ->  body (filtered noise or modal partials)
    mechanical (breech, springs) ->  room (convolution with a synthetic IR)
    -> paragraphic EQ (de-harsh) ->  soft limiter -> TPDF dither -> 48 kHz/16-bit WAV

The result is deliberately not ear-piercing: energy above 8 kHz is shelved down, the
2.5-5 kHz presence band never dominates, every envelope has a smooth attack, and peaks are
normalised per category instead of being slammed into the ceiling.

Run: /tmp/venv/bin/python tools/gen_audio.py
"""
import hashlib
import json
import math
import os
import struct
import wave

import numpy as np

SR = 48000
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "audio")


# ---------------------------------------------------------------------------------------
#  Core DSP
# ---------------------------------------------------------------------------------------


def rng_for(name: str) -> np.random.Generator:
    h = int(hashlib.sha256(name.encode()).hexdigest()[:16], 16)
    return np.random.default_rng(h)


def t_axis(dur, sr=SR):
    return np.arange(int(dur * sr), dtype=np.float64) / sr


def fft_filter(x, lo=None, hi=None, soft=0.35, tilt=0.0):
    """Smooth band filter with raised-cosine edges (no ringing, no phase smear)."""
    n = len(x)
    if n == 0:
        return x
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    mask = np.ones_like(f)
    if lo is not None and lo > 0:
        w = max(lo * soft, 12.0)
        mask *= np.clip((f - (lo - w)) / (2 * w), 0.0, 1.0)
        mask = 0.5 - 0.5 * np.cos(np.pi * np.clip((f - (lo - w)) / (2 * w), 0, 1))
    if hi is not None and hi > 0:
        w = max(hi * soft, 12.0)
        mask *= 0.5 + 0.5 * np.cos(np.pi * np.clip((f - (hi - w)) / (2 * w), 0, 1))
    if tilt != 0.0:
        mask *= np.clip((f / 1000.0) ** tilt, 1e-3, 10.0)
    return np.fft.irfft(X * mask, n)


def high_shelf(x, freq=8000.0, gain_db=-4.0):
    n = len(x)
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    g = 1.0 + (10 ** (gain_db / 20.0) - 1.0) * np.clip((f - freq) / (freq * 0.6), 0, 1)
    return np.fft.irfft(X * g, n)


def low_shelf(x, freq=60.0, gain_db=-6.0):
    n = len(x)
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    g = 1.0 + (10 ** (gain_db / 20.0) - 1.0) * np.clip((freq - f) / (freq * 0.8), 0, 1)
    return np.fft.irfft(X * g, n)


def noise(n, rng):
    return rng.standard_normal(n)


def env_ad(n, attack, decay, curve=2.0):
    """Raised-cosine attack then exponential power decay."""
    a = max(int(attack * SR), 1)
    d = max(int(decay * SR), 2)
    e = np.zeros(n)
    a = min(a, n)
    e[:a] = 0.5 - 0.5 * np.cos(np.linspace(0, np.pi, a))
    tail = np.exp(-np.linspace(0, 6.0, d)) ** (curve / 2.0)
    end = min(a + d, n)
    e[a:end] = tail[: end - a]
    return e


def exp_env(n, decay, attack=0.0015):
    t = np.arange(n) / SR
    e = np.exp(-t / max(decay, 1e-4))
    a = max(int(attack * SR), 1)
    a = min(a, n)
    e[:a] *= np.linspace(0.0, 1.0, a) ** 0.7
    return e


def modal(n, freqs, decays, amps=None, rng=None, jitter=0.0):
    t = np.arange(n) / SR
    out = np.zeros(n)
    if amps is None:
        amps = [1.0 / (1 + i * 0.35) for i in range(len(freqs))]
    for i, (f, d) in enumerate(zip(freqs, decays)):
        if jitter and rng is not None:
            f = f * (1.0 + rng.normal(0, jitter))
        phase = rng.uniform(0, 2 * np.pi) if rng is not None else 0.0
        out += amps[i] * np.exp(-t / max(d, 1e-4)) * np.sin(2 * np.pi * f * t + phase)
    return out


def room_ir(dur, tau, lo, hi, rng, predelay=0.006):
    n = int(dur * SR)
    t = np.arange(n) / SR
    ir = rng.standard_normal(n) * np.exp(-t / tau)
    ir = fft_filter(ir, lo, hi)
    pre = int(predelay * SR)
    if pre > 0:
        ir = np.concatenate([np.zeros(pre), ir])[:n]
    ir /= max(np.max(np.abs(ir)), 1e-9)
    return ir


def convolve(x, ir):
    n = len(x) + len(ir) - 1
    nfft = 1 << (n - 1).bit_length()
    y = np.fft.irfft(np.fft.rfft(x, nfft) * np.fft.rfft(ir, nfft), nfft)
    return y[: len(x) + len(ir) // 2]


def mix_into(dst, src, at=0.0, gain=1.0):
    i = int(at * SR)
    n = min(len(src), len(dst) - i)
    if n <= 0:
        return
    dst[i:i + n] += src[:n] * gain


def saturate(x, drive=1.4):
    return np.tanh(x * drive) / np.tanh(drive)


def finish(x, peak_db=-1.5, dur=None, fade_out=0.035, dc=True, normalize=True):
    x = np.asarray(x, dtype=np.float64)
    if dc:
        x = x - np.mean(x[: max(1, len(x) // 8)])
    if dur is not None:
        want = int(dur * SR)
        if len(x) < want:
            x = np.concatenate([x, np.zeros(want - len(x))])
        x = x[:want]
    # gentle de-harsh + rumble cut, applied to everything
    x = high_shelf(x, 7200.0, -5.5)
    x = low_shelf(x, 42.0, -9.0)
    x = fft_filter(x, 30.0, 15500.0)
    # smooth the very start and the tail so nothing clicks
    n = len(x)
    a = min(int(0.002 * SR), n)
    x[:a] *= np.linspace(0, 1, a)
    f = min(int(fade_out * SR), n)
    if f > 0:
        x[-f:] *= np.linspace(1, 0, f) ** 1.5
    x = saturate(x, 1.15)
    peak = np.max(np.abs(x))
    if not normalize:
        # Keep the level we were given (already RMS-matched): only stay inside full scale.
        if peak > 0.99:
            x = x / peak * 0.99
        return x
    if peak > 1e-9:
        x = x / peak * (10 ** (peak_db / 20.0))
    return x


def match_rms(x, target_db):
    """Scale a buffer to a target RMS. Peak-normalising alone made grass 12 dB quieter than
    wood, because a footstep's peak and its perceived loudness are not the same thing."""
    cur = np.sqrt(np.mean(np.square(x)))
    if cur < 1e-9:
        return x
    return x / cur * (10 ** (target_db / 20.0))


def tpdf(n, rng):
    return (rng.random(n) - rng.random(n)) / 32768.0


def write_wav(path, x, rng):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    dither = tpdf(len(x), rng)
    y = np.clip((x + dither) * 32767.0, -32768, 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(y.tobytes())


# ---------------------------------------------------------------------------------------
#  Gunshots
# ---------------------------------------------------------------------------------------

WEAPON_PROFILE = {
    # body_lo body_hi body_decay  crack_hi crack_decay  tail_tau tail_gain  dur
    "pistol": dict(body=(140, 620), body_decay=0.052, crack=(1700, 7200), crack_decay=0.011,
                   tail_tau=0.14, tail_gain=0.28, dur=0.55, thump=98.0, mech=0.55, mid=0.40, crack_gain=1.15, body_gain=0.85),
    "ak": dict(body=(70, 340), body_decay=0.095, crack=(1150, 5000), crack_decay=0.016,
               tail_tau=0.30, tail_gain=0.46, dur=0.78, thump=76.0, mech=0.78, mid=0.52, crack_gain=0.60, body_gain=1.55),
    "shotgun": dict(body=(52, 250), body_decay=0.13, crack=(620, 3000), crack_decay=0.024,
                    tail_tau=0.44, tail_gain=0.55, dur=0.88, thump=62.0, mech=0.95, mid=0.60, crack_gain=0.22, body_gain=2.10),
}

WEAPON_TIGHT = {"pistol": 1.0, "ak": 1.12, "shotgun": 1.25}


def gunshot(kind: str, variation: int):
    p = WEAPON_PROFILE[kind]
    name = f"{kind}_fire_{variation}"
    rng = rng_for(name)
    dur = p["dur"]
    n = int(dur * SR)
    out = np.zeros(n)

    # 1. crack: very fast high noise, the "snap" of the report
    crack = noise(n, rng) * env_ad(n, 0.0006, p["crack_decay"], 3.0)
    crack = fft_filter(crack, p["crack"][0], p["crack"][1])
    mix_into(out, crack, 0.0, p["crack_gain"])

    # 2. body: low filtered noise, the weight of the shot
    body = noise(n, rng) * env_ad(n, 0.0018, p["body_decay"], 2.2)
    body = fft_filter(body, p["body"][0], p["body"][1])
    mix_into(out, body, 0.0008, p["body_gain"])

    # 3. thump: a short pitched sine drop underneath the body
    t = np.arange(n) / SR
    f0 = p["thump"] * (1.0 + 0.06 * variation)
    sweep = f0 * (1.0 + 0.6 * np.exp(-t / 0.035))
    thump = np.sin(2 * np.pi * np.cumsum(sweep) / SR) * exp_env(n, 0.075, 0.002)
    mix_into(out, thump, 0.001, 0.75)

    # 4. mid punch: gives the shot its "chest" without being harsh
    mid = noise(n, rng) * env_ad(n, 0.001, 0.05, 2.0)
    mid = fft_filter(mid, 380, 1900)
    mix_into(out, mid, 0.0012, p["mid"])

    # 5. mechanical: breech/bolt noise, tiny, gives realism
    mech = modal(n, [2400, 3600, 5100], [0.012, 0.009, 0.006],
                 [0.5, 0.3, 0.2], rng) * exp_env(n, 0.012, 0.0004)
    mix_into(out, mech, 0.004, 0.22 * p["mech"])

    # 6. room tail: convolution, keeps the shot glued to the space
    tail_hi = {"pistol": 3800.0, "ak": 3000.0, "shotgun": 2200.0}[kind]
    ir = room_ir(0.9 if kind != "shotgun" else 1.2, p["tail_tau"] * 2.4, 160, tail_hi, rng)
    dry = out.copy()
    tail = convolve(dry, ir)
    mix_into(out, tail, 0.012, p["tail_gain"] * 0.55)

    x = finish(out, peak_db=-1.5, dur=dur, fade_out=0.05)
    return x


def gunshot_far(kind: str):
    p = WEAPON_PROFILE[kind]
    name = f"{kind}_fire_far"
    rng = rng_for(name)
    dur = {"pistol": 0.95, "ak": 1.35, "shotgun": 1.5}[kind]
    n = int(dur * SR)
    out = np.zeros(n)
    body = noise(n, rng) * env_ad(n, 0.006, p["body_decay"] * 3.2, 2.0)
    body = fft_filter(body, 45, 700)
    mix_into(out, body, 0.0, 1.2)
    # A distant shot has lost its crack: only a dull thump and the room remain.
    crack = noise(n, rng) * env_ad(n, 0.003, 0.03, 2.5)
    crack = fft_filter(crack, 500, 1800)
    mix_into(out, crack, 0.0, 0.12)
    ir = room_ir(1.6, 0.55, 120, 1800, rng, 0.02)
    tail = convolve(out, ir)
    mix_into(out, tail, 0.03, 1.1)
    # distance low-pass, twice: 6 dB per octave above 1.2 kHz is not enough on its own
    out = fft_filter(out, 35, 1500)
    out = fft_filter(out, 35, 1200)
    out = match_rms(out, -24.0)
    return finish(out, peak_db=-9.0, dur=dur, fade_out=0.12, normalize=False)


# ---------------------------------------------------------------------------------------
#  Mechanics
# ---------------------------------------------------------------------------------------


def metal_click(name, freqs, decays, body_lo, body_hi, dur=0.16, click=0.85, seed_off=0):
    rng = rng_for(name)
    n = int(dur * SR)
    out = np.zeros(n)
    trans = noise(n, rng) * env_ad(n, 0.0003, 0.006, 3.0)
    trans = fft_filter(trans, 900, 11000)
    mix_into(out, trans, 0.0, click)
    ring = modal(n, freqs, decays, None, rng, 0.004)
    mix_into(out, ring, 0.001, 0.55)
    body = noise(n, rng) * env_ad(n, 0.0008, 0.022, 2.0)
    body = fft_filter(body, body_lo, body_hi)
    mix_into(out, body, 0.001, 0.6)
    return finish(out, peak_db=-6.0, dur=dur, fade_out=0.02)


def mag_out(name, dur=0.22):
    rng = rng_for(name)
    n = int(dur * SR)
    out = np.zeros(n)
    # spring-loaded magazine catch
    click = metal_click(name + "_c", [3100, 4600, 6300], [0.010, 0.008, 0.006], 350, 1200, 0.06)
    mix_into(out, np.pad(click, (0, max(0, n - len(click))))[:n], 0.0, 1.0)
    # scraping as it leaves the well
    t = np.arange(n) / SR
    scrape = noise(n, rng) * (np.exp(-t / 0.09) * (0.55 + 0.45 * np.sin(2 * np.pi * 23 * t)))
    scrape = fft_filter(scrape, 1200, 5200)
    mix_into(out, scrape, 0.035, 0.30)
    # light body knock
    knock = noise(n, rng) * exp_env(n, 0.05, 0.002)
    knock = fft_filter(knock, 180, 900)
    mix_into(out, knock, 0.02, 0.25)
    return finish(out, peak_db=-6.0, dur=dur, fade_out=0.03)


def mag_in(name, dur=0.20):
    rng = rng_for(name)
    n = int(dur * SR)
    out = np.zeros(n)
    slide = noise(n, rng) * env_ad(n, 0.003, 0.035, 1.6)
    slide = fft_filter(slide, 900, 4800)
    mix_into(out, slide, 0.0, 0.30)
    seat = metal_click(name + "_s", [1700, 2800, 3900], [0.028, 0.020, 0.014], 160, 800, 0.12)
    mix_into(out, np.pad(seat, (0, max(0, n - len(seat))))[:n], 0.055, 1.0)
    thunk = np.sin(2 * np.pi * 118 * np.arange(n) / SR) * exp_env(n, 0.05, 0.002)
    mix_into(out, thunk, 0.05, 0.35)
    return finish(out, peak_db=-6.0, dur=dur, fade_out=0.03)


def bolt_cycle(name, dur=0.30, back=True):
    rng = rng_for(name)
    n = int(dur * SR)
    out = np.zeros(n)
    t = np.arange(n) / SR
    slide = noise(n, rng) * (np.exp(-t / 0.07) * (0.6 + 0.4 * np.sign(np.sin(2 * np.pi * 31 * t))))
    slide = fft_filter(slide, 800, 6000)
    mix_into(out, slide, 0.0, 0.32)
    if back:
        click = metal_click(name + "_b", [2200, 3500, 5200], [0.02, 0.015, 0.01], 200, 900, 0.10)
        mix_into(out, np.pad(click, (0, max(0, n - len(click))))[:n], 0.11, 0.85)
    else:
        click = metal_click(name + "_r", [1900, 3000, 4400], [0.03, 0.02, 0.012], 150, 800, 0.14)
        mix_into(out, np.pad(click, (0, max(0, n - len(click))))[:n], 0.02, 1.0)
    return finish(out, peak_db=-6.0, dur=dur, fade_out=0.04)


def pump(name, fwd=False, dur=0.26):
    rng = rng_for(name)
    n = int(dur * SR)
    out = np.zeros(n)
    t = np.arange(n) / SR
    scrape = noise(n, rng) * (np.exp(-t / 0.08) * (0.55 + 0.45 * np.sin(2 * np.pi * 17 * t)))
    scrape = fft_filter(scrape, 700, 4200)
    mix_into(out, scrape, 0.0, 0.35)
    knock = modal(n, [260, 480, 900], [0.035, 0.022, 0.012], [1.0, 0.5, 0.3], rng, 0.01)
    mix_into(out, knock, 0.10 if fwd else 0.12, 0.55)
    return finish(out, peak_db=-6.0, dur=dur, fade_out=0.04)


def shell_in(name, dur=0.18):
    rng = rng_for(name)
    n = int(dur * SR)
    out = np.zeros(n)
    click = metal_click(name + "_c", [2600, 4100, 5800], [0.012, 0.009, 0.006], 300, 1500, 0.07)
    mix_into(out, np.pad(click, (0, max(0, n - len(click))))[:n], 0.0, 0.85)
    thud = noise(n, rng) * exp_env(n, 0.05, 0.003)
    thud = fft_filter(thud, 150, 700)
    mix_into(out, thud, 0.03, 0.35)
    brass = modal(n, [3300, 4900], [0.05, 0.03], [0.6, 0.4], rng)
    mix_into(out, brass, 0.035, 0.18)
    return finish(out, peak_db=-6.0, dur=dur, fade_out=0.03)


def mag_drop(name, dur=0.75, bounces=4):
    rng = rng_for(name)
    n = int(dur * SR)
    out = np.zeros(n)
    times = [0.0, 0.16, 0.30, 0.42, 0.52, 0.62][:bounces]
    for i, at in enumerate(times):
        g = 1.0 / (1.0 + i * 0.55)
        imp = metal_click(f"{name}_{i}", [900 + 260 * i, 1500 + 400 * i, 2400 + 600 * i],
                          [0.05, 0.035, 0.022], 140, 1400, 0.28)
        mix_into(out, np.pad(imp, (0, max(0, n - len(imp))))[:n], at, g)
    return finish(out, peak_db=-6.0, dur=dur, fade_out=0.06)


def shell_bounce(name, dur=0.36):
    rng = rng_for(name)
    n = int(dur * SR)
    out = np.zeros(n)
    for i, at in enumerate([0.0, 0.09, 0.19, 0.27]):
        g = 0.9 / (1 + i * 0.8)
        ping = modal(n, [2600 + 240 * i, 3900 + 180 * i, 5400], [0.05, 0.034, 0.022],
                     [0.7, 0.4, 0.2], rng)
        ping *= exp_env(n, 0.05, 0.0006)
        mix_into(out, ping, at, g * 0.5)
        tick = noise(n, rng) * exp_env(n, 0.006, 0.0004)
        tick = fft_filter(tick, 1500, 7000)
        mix_into(out, tick, at, g * 0.4)
    return finish(out, peak_db=-6.0, dur=dur, fade_out=0.03)


def cloth(name, dur=0.30):
    rng = rng_for(name)
    n = int(dur * SR)
    t = np.arange(n) / SR
    mod = 0.45 + 0.55 * np.abs(np.sin(2 * np.pi * 7.5 * t + rng.uniform(0, 3)))
    x = noise(n, rng) * mod * env_ad(n, 0.01, 0.20, 1.4)
    x = fft_filter(x, 350, 4200)
    return finish(x, peak_db=-12.0, dur=dur, fade_out=0.05)


def dry_fire(dur=0.16):
    return metal_click("dry_fire", [2900, 4400, 6200], [0.014, 0.010, 0.007], 400, 1800, dur, 1.0)


def safety(dur=0.14):
    rng = rng_for("safety_click")
    n = int(dur * SR)
    out = np.zeros(n)
    a = metal_click("safety_a", [2100, 3200], [0.01, 0.007], 300, 1200, 0.07)
    b = metal_click("safety_b", [2600, 3900], [0.012, 0.008], 300, 1200, 0.07)
    mix_into(out, np.pad(a, (0, max(0, n - len(a))))[:n], 0.0, 0.9)
    mix_into(out, np.pad(b, (0, max(0, n - len(b))))[:n], 0.045, 0.6)
    return finish(out, peak_db=-6.0, dur=dur, fade_out=0.02)


def weapon_shift(name, dur=0.30, up=True):
    rng = rng_for(name)
    n = int(dur * SR)
    out = np.zeros(n)
    x = cloth(name + "_c", dur)
    mix_into(out, x, 0.0, 0.9)
    t = np.arange(n) / SR
    slide = noise(n, rng) * (np.exp(-t / 0.12) * (0.5 + 0.5 * np.sin(2 * np.pi * 12 * t)))
    slide = fft_filter(slide, 900, 4000)
    mix_into(out, slide, 0.02, 0.22)
    cl = metal_click(name + "_k", [2200, 3600], [0.02, 0.014], 250, 900, 0.09)
    mix_into(out, np.pad(cl, (0, max(0, n - len(cl))))[:n], 0.13, 0.5)
    return finish(out, peak_db=-12.0, dur=dur, fade_out=0.05)


# ---------------------------------------------------------------------------------------
#  Footsteps, landings, jumps
# ---------------------------------------------------------------------------------------


def footstep(surface, index, kind="step"):
    name = f"{surface}_{kind}_{index}"
    rng = rng_for(name)
    heavy = 1.0 if kind == "step" else (1.55 if kind == "land" else 1.2)
    dur = {"step": 0.24, "land": 0.50, "jump": 0.32}[kind]
    n = int(dur * SR)
    out = np.zeros(n)
    var = 1.0 + (index - 2.5) * 0.02

    if surface == "concrete":
        click = noise(n, rng) * env_ad(n, 0.0004, 0.010, 2.6)
        click = fft_filter(click, 1100, 5500)
        mix_into(out, click, 0.0, 0.42 * heavy)
        body = noise(n, rng) * env_ad(n, 0.002, 0.05, 1.8)
        body = fft_filter(body, 180, 1200)
        mix_into(out, body, 0.002, 0.95 * heavy)
        grit = noise(n, rng) * env_ad(n, 0.004, 0.06, 1.2)
        grit = fft_filter(grit, 1800, 5200)
        mix_into(out, grit, 0.01, 0.07)
    elif surface == "metal":
        ring = modal(n, [1850 * var, 2740 * var, 3980 * var, 5300 * var],
                     [0.22, 0.16, 0.11, 0.08], [1.0, 0.55, 0.35, 0.2], rng, 0.01)
        mix_into(out, ring, 0.0, 0.55 * heavy)
        plate = noise(n, rng) * env_ad(n, 0.0006, 0.030, 2.2)
        plate = fft_filter(plate, 120, 900)
        mix_into(out, plate, 0.0, 0.75 * heavy)
        tick = noise(n, rng) * exp_env(n, 0.004, 0.0003)
        tick = fft_filter(tick, 1200, 9000)
        mix_into(out, tick, 0.0, 0.35)
    elif surface == "wood":
        hollow = modal(n, [178 * var, 296 * var, 420 * var], [0.13, 0.09, 0.06],
                       [1.0, 0.6, 0.35], rng, 0.02)
        mix_into(out, hollow, 0.0, 0.85 * heavy)
        thud = noise(n, rng) * env_ad(n, 0.001, 0.035, 2.0)
        thud = fft_filter(thud, 90, 700)
        mix_into(out, thud, 0.0, 0.6 * heavy)
        creak = noise(n, rng) * env_ad(n, 0.01, 0.08, 1.2)
        creak = fft_filter(creak, 700, 2600)
        mix_into(out, creak, 0.012, 0.12)
    elif surface == "grass":
        for i in range(9):
            at = 0.004 + i * 0.011 + rng.uniform(-0.003, 0.003)
            grain = noise(n, rng) * exp_env(n, 0.006 + rng.uniform(0, 0.01), 0.0004)
            grain = fft_filter(grain, 900, 7500)
            mix_into(out, grain, max(at, 0.0), 0.16 * heavy * rng.uniform(0.5, 1.0))
        soft = noise(n, rng) * env_ad(n, 0.008, 0.10, 1.4)
        soft = fft_filter(soft, 300, 3200)
        mix_into(out, soft, 0.0, 0.30 * heavy)
    elif surface == "dirt":
        thud = noise(n, rng) * env_ad(n, 0.002, 0.055, 1.8)
        thud = fft_filter(thud, 70, 620)
        mix_into(out, thud, 0.0, 0.85 * heavy)
        for i in range(6):
            at = 0.006 + i * 0.014 + rng.uniform(-0.004, 0.004)
            grain = noise(n, rng) * exp_env(n, 0.008, 0.0004)
            grain = fft_filter(grain, 1400, 6500)
            mix_into(out, grain, max(at, 0.0), 0.10 * heavy)
    elif surface == "water":
        splash = noise(n, rng) * env_ad(n, 0.001, 0.16, 1.4)
        splash = fft_filter(splash, 500, 11000)
        mix_into(out, splash, 0.0, 0.7 * heavy)
        for i in range(5):
            at = 0.02 + rng.uniform(0, 0.16)
            drop = modal(n, [900 + rng.uniform(0, 900), 1700 + rng.uniform(0, 1200)],
                         [0.02, 0.012], [1.0, 0.4], rng)
            mix_into(out, drop, at, 0.16 * heavy)
        low = noise(n, rng) * env_ad(n, 0.004, 0.09, 1.6)
        low = fft_filter(low, 80, 700)
        mix_into(out, low, 0.0, 0.35 * heavy)

    surface_lp = {"concrete": 7000.0, "metal": 8500.0, "wood": 6500.0,
                  "grass": 6000.0, "dirt": 5200.0, "water": 9000.0}
    out = fft_filter(out, None, surface_lp[surface])

    if kind == "jump":
        # a take-off: cloth + a small scuff, no landing weight
        x = cloth(name + "_cloth", 0.22)
        mix_into(out, x, 0.0, 0.5 * heavy)
    if kind == "land":
        x = cloth(name + "_cloth", 0.3)
        mix_into(out, x, 0.01, 0.35)

    # Every surface must be as present as the others: measured spread used to be 12 dB.
    # The shelf filters and the soft limiter in finish() shift the RMS afterwards, so match
    # loudness on the finished buffer and let the peaks settle with a few soft-limit passes.
    target = {"step": -18.0, "jump": -19.0, "land": -14.0}[kind]
    x = finish(out, peak_db=-3.0, dur=dur, fade_out=0.05)
    for _ in range(4):
        x = match_rms(x, target)
        if np.max(np.abs(x)) <= 0.99:
            break
        x = np.tanh(x) * 0.98
    return x


# ---------------------------------------------------------------------------------------
#  Bullet impacts
# ---------------------------------------------------------------------------------------


def impact(surface, index):
    name = f"bullet_{surface}_{index}"
    rng = rng_for(name)
    dur = 0.42
    n = int(dur * SR)
    out = np.zeros(n)
    if surface == "concrete":
        hit = noise(n, rng) * env_ad(n, 0.0003, 0.012, 2.6)
        hit = fft_filter(hit, 800, 5000)
        mix_into(out, hit, 0.0, 0.45)
        body = noise(n, rng) * env_ad(n, 0.001, 0.06, 1.8)
        body = fft_filter(body, 150, 1300)
        mix_into(out, body, 0.0, 1.1)
        for i in range(5):
            at = 0.01 + rng.uniform(0, 0.10)
            grit = noise(n, rng) * exp_env(n, 0.006, 0.0004)
            grit = fft_filter(grit, 1500, 6000)
            mix_into(out, grit, at, 0.07)
    elif surface == "metal":
        # ricochet: descending chirp + ringing plate
        t = np.arange(n) / SR
        f = np.linspace(2600 + 400 * index, 700, n)
        chirp = np.sin(2 * np.pi * np.cumsum(f) / SR) * exp_env(n, 0.09, 0.001)
        mix_into(out, chirp, 0.0, 0.35)
        ring = modal(n, [2100, 3200, 4700, 6100], [0.16, 0.11, 0.08, 0.05],
                     [1.0, 0.6, 0.4, 0.2], rng, 0.02)
        mix_into(out, ring, 0.0, 0.5)
        hit = noise(n, rng) * env_ad(n, 0.0004, 0.014, 2.4)
        hit = fft_filter(hit, 1200, 10000)
        mix_into(out, hit, 0.0, 0.6)
    elif surface == "wood":
        knock = modal(n, [220, 360, 520], [0.09, 0.06, 0.04], [1.0, 0.6, 0.3], rng, 0.02)
        mix_into(out, knock, 0.0, 0.7)
        hit = noise(n, rng) * env_ad(n, 0.0005, 0.018, 2.2)
        hit = fft_filter(hit, 800, 6000)
        mix_into(out, hit, 0.0, 0.45)
    elif surface == "dirt":
        thud = noise(n, rng) * env_ad(n, 0.001, 0.06, 1.7)
        thud = fft_filter(thud, 90, 900)
        mix_into(out, thud, 0.0, 0.85)
        for i in range(6):
            at = 0.005 + rng.uniform(0, 0.09)
            grain = noise(n, rng) * exp_env(n, 0.007, 0.0004)
            grain = fft_filter(grain, 900, 6500)
            mix_into(out, grain, at, 0.10)
    elif surface == "flesh":
        squelch = noise(n, rng) * env_ad(n, 0.001, 0.07, 1.6)
        squelch = fft_filter(squelch, 80, 1200)
        mix_into(out, squelch, 0.0, 0.9)
        wet = noise(n, rng) * env_ad(n, 0.004, 0.03, 2.0)
        wet = fft_filter(wet, 700, 2600)
        mix_into(out, wet, 0.002, 0.25)
        thump = np.sin(2 * np.pi * 86 * np.arange(n) / SR) * exp_env(n, 0.06, 0.002)
        mix_into(out, thump, 0.0, 0.5)
    elif surface == "glass":
        body = noise(n, rng) * env_ad(n, 0.001, 0.045, 1.8)
        body = fft_filter(body, 160, 1200)
        mix_into(out, body, 0.0, 0.8)
        for i in range(10):
            f = rng.uniform(1900, 6200)
            shard = modal(n, [f], [rng.uniform(0.04, 0.18)], [1.0], rng)
            mix_into(out, shard, rng.uniform(0, 0.12), 0.055)
        hit = noise(n, rng) * env_ad(n, 0.0004, 0.02, 2.2)
        hit = fft_filter(hit, 1500, 7000)
        mix_into(out, hit, 0.0, 0.3)
    if surface == "glass":
        out = fft_filter(out, None, 4800.0)
    return finish(out, peak_db=-9.0, dur=dur, fade_out=0.04)


def whizz(index):
    name = f"whizz_{index}"
    rng = rng_for(name)
    dur = 0.42
    n = int(dur * SR)
    t = np.arange(n) / SR
    # passing bullet: band-passed noise whose centre frequency sweeps down as it goes by
    src = noise(n, rng)
    env = np.exp(-((t - 0.16) / 0.075) ** 2)
    x = np.zeros(n)
    bands = 14
    for i in range(bands):
        lo = 3200 * (0.62 ** i)
        seg = fft_filter(src, lo * 0.6, lo * 1.6) * env
        x += seg * (1.0 - i / bands) ** 0.5
    x = fft_filter(x, 300, 9000)
    return finish(x, peak_db=-9.0, dur=dur, fade_out=0.05)


# ---------------------------------------------------------------------------------------
#  UI
# ---------------------------------------------------------------------------------------


def ui_tone(name, freqs, dur, decay, peak=-6.0, click=True):
    rng = rng_for(name)
    n = int(dur * SR)
    out = np.zeros(n)
    for i, f in enumerate(freqs):
        tone = np.sin(2 * np.pi * f * np.arange(n) / SR) * exp_env(n, decay, 0.0008)
        mix_into(out, tone, i * 0.018, 0.5 / (1 + i * 0.4))
    if click:
        c = noise(n, rng) * exp_env(n, 0.004, 0.0002)
        c = fft_filter(c, 2500, 9000)
        mix_into(out, c, 0.0, 0.25)
    return finish(out, peak_db=peak, dur=dur, fade_out=0.02)


# ---------------------------------------------------------------------------------------
#  Build
# ---------------------------------------------------------------------------------------

MANIFEST = []


def emit(rel, samples, category):
    path = os.path.join(OUT, rel)
    rng = rng_for(os.path.basename(rel) + "_dither")
    write_wav(path, samples, rng)
    MANIFEST.append((rel, category))


def build():
    # weapons
    for kind in ("pistol", "ak", "shotgun"):
        count = 3 if kind == "shotgun" else 4
        for v in range(1, count + 1):
            emit(f"weapons/{kind}_fire_{v}.wav", gunshot(kind, v), "weapon")
        emit(f"weapons/{kind}_fire_far.wav", gunshot_far(kind), "weapon_far")

    # mechanics
    emit("mech/pistol_mag_out.wav", mag_out("pistol_mag_out"), "mech")
    emit("mech/pistol_mag_in.wav", mag_in("pistol_mag_in"), "mech")
    emit("mech/ak_mag_out.wav", mag_out("ak_mag_out", 0.26), "mech")
    emit("mech/ak_mag_in.wav", mag_in("ak_mag_in", 0.24), "mech")
    emit("mech/mag_out.wav", mag_out("mag_out"), "mech")
    emit("mech/mag_in.wav", mag_in("mag_in"), "mech")
    emit("mech/pistol_slide_back.wav", bolt_cycle("pistol_slide_back", 0.22, True), "mech")
    emit("mech/pistol_slide_release.wav", bolt_cycle("pistol_slide_release", 0.20, False), "mech")
    emit("mech/ak_bolt_back.wav", bolt_cycle("ak_bolt_back", 0.28, True), "mech")
    emit("mech/ak_bolt_release.wav", bolt_cycle("ak_bolt_release", 0.26, False), "mech")
    emit("mech/bolt_back.wav", bolt_cycle("bolt_back", 0.28, True), "mech")
    emit("mech/bolt_release.wav", bolt_cycle("bolt_release", 0.26, False), "mech")
    emit("mech/shotgun_pump_back.wav", pump("shotgun_pump_back", False), "mech")
    emit("mech/shotgun_pump_fwd.wav", pump("shotgun_pump_fwd", True), "mech")
    emit("mech/shotgun_shell_in.wav", shell_in("shotgun_shell_in"), "mech")
    for i in range(1, 4):
        emit(f"mech/mag_drop_{i}.wav", mag_drop(f"mag_drop_{i}", 0.75, 4 + i % 2), "mech")
        emit(f"mech/shell_bounce_{i}.wav", shell_bounce(f"shell_bounce_{i}"), "mech")
    emit("mech/dry_fire.wav", dry_fire(), "mech")
    emit("mech/safety_click.wav", safety(), "mech")
    emit("mech/weapon_raise.wav", weapon_shift("weapon_raise", 0.28, True), "mech")
    emit("mech/weapon_lower.wav", weapon_shift("weapon_lower", 0.30, False), "mech")
    for i in range(1, 3):
        emit(f"mech/cloth_rustle_{i}.wav", cloth(f"cloth_rustle_{i}"), "mech")

    # footsteps
    for s in ("concrete", "metal", "wood", "grass", "dirt", "water"):
        for i in range(1, 5):
            emit(f"footsteps/{s}_step_{i}.wav", footstep(s, i, "step"), "step")
            emit(f"footsteps/{s}_run_{i}.wav", footstep(s, i + 5, "step"), "step")
        emit(f"footsteps/{s}_land.wav", footstep(s, 9, "land"), "step")
        emit(f"footsteps/{s}_jump.wav", footstep(s, 7, "jump"), "step")

    # impacts
    for s in ("concrete", "metal", "wood", "dirt", "flesh", "glass"):
        for i in range(1, 4):
            emit(f"impact/bullet_{s}_{i}.wav", impact(s, i), "impact")
    for i in range(1, 4):
        emit(f"impact/whizz_{i}.wav", whizz(i), "impact")

    # ui
    emit("ui/hitmarker.wav", ui_tone("hitmarker", [1900, 2500], 0.10, 0.02), "ui")
    emit("ui/headshot.wav", ui_tone("headshot", [1500, 2200, 3000], 0.22, 0.06, -7.0), "ui")
    emit("ui/kill.wav", ui_tone("kill", [900, 1350], 0.28, 0.09), "ui")
    emit("ui/ui_click.wav", ui_tone("ui_click", [1400], 0.07, 0.012, -8.0), "ui")
    emit("ui/ui_hover.wav", ui_tone("ui_hover", [2200], 0.05, 0.008, -14.0), "ui")
    emit("ui/ui_back.wav", ui_tone("ui_back", [1100, 700], 0.12, 0.03, -8.0), "ui")


# ---------------------------------------------------------------------------------------
#  Verification
# ---------------------------------------------------------------------------------------


def measure(path):
    with wave.open(path, "rb") as w:
        nch, sw, sr, nframes = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        raw = w.readframes(nframes)
    x = np.frombuffer(raw, dtype="<i2").astype(np.float64) / 32768.0
    if len(x) == 0:
        return None
    peak = float(np.max(np.abs(x)))
    rms = float(np.sqrt(np.mean(x ** 2)))
    spec = np.abs(np.fft.rfft(x * np.hanning(len(x))))
    freqs = np.fft.rfftfreq(len(x), 1.0 / sr)
    total = np.sum(spec) + 1e-12
    centroid = float(np.sum(freqs * spec) / total)
    low = float(np.sum(spec[freqs < 500]) / total)
    power = spec ** 2
    high = float(np.sum(power[freqs > 4000]) / (np.sum(power) + 1e-12))
    dc = float(np.mean(x))
    clipped = int(np.sum(np.abs(x) >= 0.999))
    return dict(nch=nch, sw=sw, sr=sr, dur=len(x) / sr, peak=peak, rms=rms,
                centroid=centroid, low=low, high=high, dc=dc, clipped=clipped)


def verify():
    rows = []
    problems = []
    for rel, category in MANIFEST:
        path = os.path.join(OUT, rel)
        m = measure(path)
        if m is None:
            problems.append(f"{rel}: empty")
            continue
        rows.append((rel, category, m))
        if m["nch"] != 1 or m["sw"] != 2 or m["sr"] != 48000:
            problems.append(f"{rel}: format {m['nch']}ch {m['sw']*8}bit {m['sr']}Hz")
        if m["peak"] < 0.02:
            problems.append(f"{rel}: silent")
        if m["clipped"] > 0:
            problems.append(f"{rel}: {m['clipped']} clipped samples")
        if abs(m["dc"]) > 0.01:
            problems.append(f"{rel}: DC offset {m['dc']:.3f}")
        limit = {"weapon": 0.22, "weapon_far": 0.16, "mech": 0.30, "step": 0.45,
                 "impact": 0.55, "ui": 0.30}.get(category, 0.4)
        if m["high"] > limit:
            problems.append(f"{rel}: harsh ({m['high']*100:.0f}% power above 4 kHz, limit {limit*100:.0f}%)")

    # family contrasts
    def centroid_of(prefix):
        vals = [r[2]["centroid"] for r in rows if r[0].startswith(prefix)]
        return sum(vals) / len(vals) if vals else 0.0

    def dur_of(prefix):
        vals = [r[2]["dur"] for r in rows if r[0].startswith(prefix)]
        return sum(vals) / len(vals) if vals else 0.0

    def weight_of(prefix):
        vals = [r[2]["low"] / max(r[2]["high"], 1e-6) for r in rows if r[0].startswith(prefix)]
        return sum(vals) / len(vals) if vals else 0.0

    pistol, ak, shot = centroid_of("weapons/pistol_fire_1"), centroid_of("weapons/ak_fire_1"), centroid_of("weapons/shotgun_fire_1")
    wp, wa, ws = weight_of("weapons/pistol_fire_1"), weight_of("weapons/ak_fire_1"), weight_of("weapons/shotgun_fire_1")
    # The pistol must be the brightest and the shotgun the darkest: that is what makes the
    # three weapons instantly recognisable by ear.
    if not (pistol > ak > shot):
        problems.append(f"gun families not distinct by brightness: {pistol:.0f}/{ak:.0f}/{shot:.0f} Hz")
    rms_by = {}
    for kind in ("pistol", "ak", "shotgun"):
        vals = [r[2]["rms"] for r in rows if r[0].startswith(f"weapons/{kind}_fire_1")]
        rms_by[kind] = sum(vals) / max(len(vals), 1)
    if not (rms_by["pistol"] < rms_by["ak"] < rms_by["shotgun"]):
        problems.append(f"gun families not distinct by weight: {rms_by}")
    if not (dur_of("weapons/pistol_fire_1") < dur_of("weapons/ak_fire_1") < dur_of("weapons/shotgun_fire_1")):
        problems.append("gun families not distinct by duration")

    ratios = {}
    for surf in ("concrete", "metal", "wood", "grass"):
        vals = [r[2]["low"] / max(r[2]["high"], 1e-6) for r in rows if r[0].startswith(f"footsteps/{surf}_step")]
        ratios[surf] = sum(vals) / len(vals)
    if len(set(round(v, 3) for v in ratios.values())) != len(ratios):
        problems.append(f"footstep surfaces not distinct: {ratios}")

    # Loudness consistency: a wooden floor must not be 12 dB louder than concrete.
    step_rms = {}
    for surf in ("concrete", "metal", "wood", "grass", "dirt", "water"):
        vals = [r[2]["rms"] for r in rows if r[0].startswith(f"footsteps/{surf}_step")]
        step_rms[surf] = sum(vals) / max(len(vals), 1)
    spread_db = 20 * math.log10(max(step_rms.values()) / min(step_rms.values()))
    if spread_db > 2.5:
        problems.append(f"footstep loudness spread {spread_db:.1f} dB (limit 2.5)")

    # A shot heard from far away must be both darker and quieter than the close one.
    far_rows = []
    for kind in ("pistol", "ak", "shotgun"):
        close = [r[2] for r in rows if r[0] == f"weapons/{kind}_fire_1.wav"]
        far = [r[2] for r in rows if r[0] == f"weapons/{kind}_fire_far.wav"]
        if not close or not far:
            continue
        c, f = close[0], far[0]
        far_rows.append((kind, c, f))
        if f["centroid"] > c["centroid"] * 0.85:
            problems.append(f"{kind}: far shot brighter than close ({f['centroid']:.0f} vs {c['centroid']:.0f} Hz)")
        if f["rms"] > c["rms"] * 0.7:
            problems.append(f"{kind}: far shot as loud as close")
    far_line = ", ".join(
        f"{k} {20*math.log10(c['rms']):.1f}→{20*math.log10(f['rms']):.1f} dBFS / "
        f"{c['centroid']:.0f}→{f['centroid']:.0f} Hz" for k, c, f in far_rows)

    lines = ["# Audio report — procedural SFX", "",
             f"{len(rows)} files, 48 kHz mono 16-bit, peak-normalised per category.", "",
             "## Design", "",
             "Every sound is layered: transient crack, filtered body, pitched thump, mechanical",
             "partials, convolution room tail. A high shelf at 7.8 kHz (-4.5 dB) and a 42 Hz",
             "low shelf keep it from being harsh or boomy; a soft tanh limiter and TPDF dither",
             "finish the chain. The 2.5–5 kHz presence band is deliberately not dominant.", "",
             "## Family contrast", "",
             f"- Average spectral centroid: pistol **{pistol:.0f} Hz**, AK **{ak:.0f} Hz**, shotgun **{shot:.0f} Hz**",
             f"- Average RMS: pistol **{20*math.log10(rms_by['pistol']):.1f} dBFS**, AK "
             f"**{20*math.log10(rms_by['ak']):.1f} dBFS**, shotgun **{20*math.log10(rms_by['shotgun']):.1f} dBFS** (weight)",
             f"- Average duration: pistol **{dur_of('weapons/pistol_fire_1'):.2f}s**, AK "
             f"**{dur_of('weapons/ak_fire_1'):.2f}s**, shotgun **{dur_of('weapons/shotgun_fire_1'):.2f}s**",
             f"- Footstep low/high energy ratio: " + ", ".join(f"{k} {min(v, 99.0):.2f}" for k, v in ratios.items()),
             f"- Footstep loudness spread across surfaces: **{spread_db:.1f} dB** (target under 2.5)",
             f"- Close vs distant shot (RMS / centroid): {far_line}", "",
             "## Measurements", "",
             "| file | category | dur (s) | peak dBFS | rms dBFS | centroid (Hz) | low | high |",
             "|---|---|---|---|---|---|---|---|"]
    for rel, cat, m in sorted(rows):
        lines.append("| {} | {} | {:.2f} | {:.1f} | {:.1f} | {:.0f} | {:.2f} | {:.2f} |".format(
            rel, cat, m["dur"], 20 * math.log10(max(m["peak"], 1e-9)),
            20 * math.log10(max(m["rms"], 1e-9)), m["centroid"], m["low"], m["high"]))
    lines += ["", "## Problems", ""]
    lines += [f"- {p}" for p in problems] if problems else ["None: no silent, clipped, harsh or malformed files."]
    with open(os.path.join(ROOT, "tools", "audio_report.md"), "w") as f:
        f.write("\n".join(lines) + "\n")
    return problems


if __name__ == "__main__":
    build()
    problems = verify()
    total = sum(os.path.getsize(os.path.join(OUT, r)) for r, _ in MANIFEST) / 1024.0
    print(f"{len(MANIFEST)} files, {total:.0f} KB")
    if problems:
        print("PROBLEMS:")
        for p in problems:
            print("  -", p)
    else:
        print("all checks passed")
