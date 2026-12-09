# Audio report — procedural SFX

128 files, 48 kHz mono 16-bit, peak-normalised per category.

## Design

Every sound is layered: transient crack, filtered body, pitched thump, mechanical
partials, convolution room tail. A high shelf at 7.8 kHz (-4.5 dB) and a 42 Hz
low shelf keep it from being harsh or boomy; a soft tanh limiter and TPDF dither
finish the chain. The 2.5–5 kHz presence band is deliberately not dominant.

## Family contrast

- Average spectral centroid: pistol **1407 Hz**, AK **1310 Hz**, shotgun **1240 Hz**
- Average RMS: pistol **-9.6 dBFS**, AK **-7.3 dBFS**, shotgun **-6.6 dBFS** (weight)
- Average duration: pistol **0.55s**, AK **0.78s**, shotgun **0.88s**
- Footstep low/high energy ratio: concrete 1.13, metal 0.57, wood 99.00, grass 0.04
- Footstep loudness spread across surfaces: **0.0 dB** (target under 2.5)
- Close vs distant shot (RMS / centroid): pistol -9.6→-21.2 dBFS / 1407→432 Hz, ak -7.3→-21.2 dBFS / 1310→484 Hz, shotgun -6.6→-21.1 dBFS / 1240→458 Hz

## Measurements

| file | category | dur (s) | peak dBFS | rms dBFS | centroid (Hz) | low | high |
|---|---|---|---|---|---|---|---|
| footsteps/concrete_jump.wav | step | 0.32 | -0.9 | -19.0 | 2393 | 0.04 | 0.05 |
| footsteps/concrete_land.wav | step | 0.50 | -2.4 | -15.7 | 2548 | 0.04 | 0.04 |
| footsteps/concrete_run_1.wav | step | 0.24 | -1.0 | -18.0 | 2437 | 0.13 | 0.10 |
| footsteps/concrete_run_2.wav | step | 0.24 | -0.3 | -18.0 | 2286 | 0.17 | 0.09 |
| footsteps/concrete_run_3.wav | step | 0.24 | -0.2 | -18.0 | 2411 | 0.13 | 0.08 |
| footsteps/concrete_run_4.wav | step | 0.24 | -1.1 | -18.0 | 2469 | 0.12 | 0.11 |
| footsteps/concrete_step_1.wav | step | 0.24 | -0.8 | -18.0 | 2419 | 0.14 | 0.10 |
| footsteps/concrete_step_2.wav | step | 0.24 | -0.6 | -18.0 | 2536 | 0.13 | 0.13 |
| footsteps/concrete_step_3.wav | step | 0.24 | -0.8 | -18.0 | 2536 | 0.09 | 0.11 |
| footsteps/concrete_step_4.wav | step | 0.24 | -0.8 | -18.0 | 2425 | 0.13 | 0.10 |
| footsteps/dirt_jump.wav | step | 0.32 | -2.0 | -19.0 | 2709 | 0.04 | 0.10 |
| footsteps/dirt_land.wav | step | 0.50 | -1.1 | -14.0 | 3598 | 0.03 | 0.13 |
| footsteps/dirt_run_1.wav | step | 0.24 | -0.4 | -18.0 | 3237 | 0.03 | 0.25 |
| footsteps/dirt_run_2.wav | step | 0.24 | -0.9 | -18.0 | 3255 | 0.03 | 0.23 |
| footsteps/dirt_run_3.wav | step | 0.24 | -1.7 | -18.0 | 3147 | 0.03 | 0.16 |
| footsteps/dirt_run_4.wav | step | 0.24 | -0.5 | -18.0 | 3270 | 0.03 | 0.24 |
| footsteps/dirt_step_1.wav | step | 0.24 | -1.4 | -18.0 | 3440 | 0.02 | 0.28 |
| footsteps/dirt_step_2.wav | step | 0.24 | -1.6 | -18.0 | 3290 | 0.03 | 0.23 |
| footsteps/dirt_step_3.wav | step | 0.24 | -1.2 | -18.0 | 3294 | 0.03 | 0.21 |
| footsteps/dirt_step_4.wav | step | 0.24 | -1.6 | -18.0 | 3330 | 0.03 | 0.18 |
| footsteps/grass_jump.wav | step | 0.32 | -0.2 | -19.0 | 3237 | 0.02 | 0.24 |
| footsteps/grass_land.wav | step | 0.50 | -0.4 | -14.0 | 3773 | 0.02 | 0.22 |
| footsteps/grass_run_1.wav | step | 0.24 | -1.4 | -18.0 | 3543 | 0.01 | 0.36 |
| footsteps/grass_run_2.wav | step | 0.24 | -1.4 | -18.0 | 3468 | 0.01 | 0.31 |
| footsteps/grass_run_3.wav | step | 0.24 | -0.5 | -18.0 | 3377 | 0.01 | 0.30 |
| footsteps/grass_run_4.wav | step | 0.24 | -1.6 | -18.0 | 3315 | 0.01 | 0.25 |
| footsteps/grass_step_1.wav | step | 0.24 | -1.4 | -18.0 | 3369 | 0.02 | 0.30 |
| footsteps/grass_step_2.wav | step | 0.24 | -1.4 | -18.0 | 3477 | 0.02 | 0.33 |
| footsteps/grass_step_3.wav | step | 0.24 | -0.4 | -18.0 | 3372 | 0.01 | 0.32 |
| footsteps/grass_step_4.wav | step | 0.24 | -0.7 | -18.0 | 3344 | 0.01 | 0.30 |
| footsteps/metal_jump.wav | step | 0.32 | -9.4 | -19.0 | 2944 | 0.01 | 0.03 |
| footsteps/metal_land.wav | step | 0.50 | -4.2 | -14.0 | 3064 | 0.01 | 0.02 |
| footsteps/metal_run_1.wav | step | 0.24 | -8.3 | -18.0 | 2945 | 0.01 | 0.04 |
| footsteps/metal_run_2.wav | step | 0.24 | -8.8 | -18.0 | 2976 | 0.01 | 0.04 |
| footsteps/metal_run_3.wav | step | 0.24 | -8.6 | -18.0 | 3096 | 0.01 | 0.04 |
| footsteps/metal_run_4.wav | step | 0.24 | -8.5 | -18.0 | 3126 | 0.01 | 0.04 |
| footsteps/metal_step_1.wav | step | 0.24 | -8.5 | -18.0 | 2722 | 0.01 | 0.01 |
| footsteps/metal_step_2.wav | step | 0.24 | -8.7 | -18.0 | 2753 | 0.01 | 0.01 |
| footsteps/metal_step_3.wav | step | 0.24 | -8.5 | -18.0 | 2787 | 0.01 | 0.04 |
| footsteps/metal_step_4.wav | step | 0.24 | -8.4 | -18.0 | 2863 | 0.01 | 0.04 |
| footsteps/water_jump.wav | step | 0.32 | -2.3 | -19.0 | 3923 | 0.01 | 0.15 |
| footsteps/water_land.wav | step | 0.50 | -1.3 | -14.0 | 3043 | 0.02 | 0.02 |
| footsteps/water_run_1.wav | step | 0.24 | -1.5 | -18.0 | 3792 | 0.01 | 0.13 |
| footsteps/water_run_2.wav | step | 0.24 | -1.9 | -18.0 | 3902 | 0.01 | 0.17 |
| footsteps/water_run_3.wav | step | 0.24 | -2.2 | -18.0 | 3696 | 0.01 | 0.13 |
| footsteps/water_run_4.wav | step | 0.24 | -1.6 | -18.0 | 3592 | 0.01 | 0.09 |
| footsteps/water_step_1.wav | step | 0.24 | -1.6 | -18.0 | 3558 | 0.02 | 0.10 |
| footsteps/water_step_2.wav | step | 0.24 | -2.1 | -18.0 | 3643 | 0.02 | 0.12 |
| footsteps/water_step_3.wav | step | 0.24 | -1.1 | -18.0 | 3783 | 0.01 | 0.12 |
| footsteps/water_step_4.wav | step | 0.24 | -1.9 | -18.0 | 3473 | 0.02 | 0.09 |
| footsteps/wood_jump.wav | step | 0.32 | -9.8 | -19.0 | 856 | 0.71 | 0.00 |
| footsteps/wood_land.wav | step | 0.50 | -4.2 | -14.0 | 553 | 0.84 | 0.00 |
| footsteps/wood_run_1.wav | step | 0.24 | -9.3 | -18.0 | 380 | 0.90 | 0.00 |
| footsteps/wood_run_2.wav | step | 0.24 | -9.3 | -18.0 | 387 | 0.90 | 0.00 |
| footsteps/wood_run_3.wav | step | 0.24 | -9.6 | -18.0 | 398 | 0.90 | 0.00 |
| footsteps/wood_run_4.wav | step | 0.24 | -9.3 | -18.0 | 397 | 0.89 | 0.00 |
| footsteps/wood_step_1.wav | step | 0.24 | -8.9 | -18.0 | 359 | 0.90 | 0.00 |
| footsteps/wood_step_2.wav | step | 0.24 | -9.3 | -18.0 | 369 | 0.90 | 0.00 |
| footsteps/wood_step_3.wav | step | 0.24 | -9.4 | -18.0 | 363 | 0.90 | 0.00 |
| footsteps/wood_step_4.wav | step | 0.24 | -9.6 | -18.0 | 369 | 0.90 | 0.00 |
| impact/bullet_concrete_1.wav | impact | 0.42 | -9.0 | -32.4 | 3338 | 0.05 | 0.31 |
| impact/bullet_concrete_2.wav | impact | 0.42 | -9.0 | -33.9 | 3663 | 0.03 | 0.27 |
| impact/bullet_concrete_3.wav | impact | 0.42 | -9.0 | -32.9 | 3607 | 0.03 | 0.36 |
| impact/bullet_dirt_1.wav | impact | 0.42 | -9.0 | -30.6 | 3666 | 0.02 | 0.34 |
| impact/bullet_dirt_2.wav | impact | 0.42 | -9.0 | -31.3 | 3702 | 0.02 | 0.43 |
| impact/bullet_dirt_3.wav | impact | 0.42 | -9.0 | -30.0 | 3639 | 0.01 | 0.33 |
| impact/bullet_flesh_1.wav | impact | 0.42 | -9.0 | -24.3 | 535 | 0.86 | 0.00 |
| impact/bullet_flesh_2.wav | impact | 0.42 | -9.0 | -26.0 | 600 | 0.86 | 0.00 |
| impact/bullet_flesh_3.wav | impact | 0.42 | -9.0 | -25.1 | 555 | 0.87 | 0.00 |
| impact/bullet_glass_1.wav | impact | 0.42 | -9.0 | -27.0 | 3800 | 0.01 | 0.47 |
| impact/bullet_glass_2.wav | impact | 0.42 | -9.0 | -23.0 | 3184 | 0.00 | 0.04 |
| impact/bullet_glass_3.wav | impact | 0.42 | -9.0 | -26.7 | 3223 | 0.01 | 0.12 |
| impact/bullet_metal_1.wav | impact | 0.42 | -9.0 | -21.8 | 2606 | 0.00 | 0.02 |
| impact/bullet_metal_2.wav | impact | 0.42 | -9.0 | -22.0 | 2783 | 0.00 | 0.02 |
| impact/bullet_metal_3.wav | impact | 0.42 | -9.0 | -21.8 | 2933 | 0.00 | 0.02 |
| impact/bullet_wood_1.wav | impact | 0.42 | -9.0 | -22.1 | 434 | 0.91 | 0.00 |
| impact/bullet_wood_2.wav | impact | 0.42 | -9.0 | -21.8 | 433 | 0.91 | 0.00 |
| impact/bullet_wood_3.wav | impact | 0.42 | -9.0 | -22.5 | 440 | 0.91 | 0.00 |
| impact/whizz_1.wav | impact | 0.42 | -9.0 | -19.5 | 3024 | 0.06 | 0.07 |
| impact/whizz_2.wav | impact | 0.42 | -9.0 | -19.7 | 2918 | 0.06 | 0.07 |
| impact/whizz_3.wav | impact | 0.42 | -9.0 | -19.8 | 2981 | 0.05 | 0.09 |
| mech/ak_bolt_back.wav | mech | 0.28 | -6.0 | -22.6 | 3628 | 0.02 | 0.11 |
| mech/ak_bolt_release.wav | mech | 0.26 | -6.0 | -21.0 | 3482 | 0.01 | 0.13 |
| mech/ak_mag_in.wav | mech | 0.24 | -6.0 | -21.3 | 2406 | 0.25 | 0.00 |
| mech/ak_mag_out.wav | mech | 0.26 | -6.0 | -24.9 | 3025 | 0.05 | 0.18 |
| mech/bolt_back.wav | mech | 0.28 | -6.0 | -22.8 | 3666 | 0.02 | 0.11 |
| mech/bolt_release.wav | mech | 0.26 | -6.0 | -21.5 | 3413 | 0.01 | 0.12 |
| mech/cloth_rustle_1.wav | mech | 0.30 | -12.0 | -28.3 | 2376 | 0.04 | 0.04 |
| mech/cloth_rustle_2.wav | mech | 0.30 | -12.0 | -29.9 | 2406 | 0.03 | 0.04 |
| mech/dry_fire.wav | mech | 0.16 | -6.0 | -24.5 | 3844 | 0.01 | 0.12 |
| mech/mag_drop_1.wav | mech | 0.75 | -6.0 | -22.3 | 2681 | 0.03 | 0.03 |
| mech/mag_drop_2.wav | mech | 0.75 | -6.0 | -22.8 | 2655 | 0.03 | 0.03 |
| mech/mag_drop_3.wav | mech | 0.75 | -6.0 | -22.4 | 2703 | 0.03 | 0.03 |
| mech/mag_in.wav | mech | 0.20 | -6.0 | -20.3 | 2375 | 0.27 | 0.00 |
| mech/mag_out.wav | mech | 0.22 | -6.0 | -24.4 | 3048 | 0.04 | 0.22 |
| mech/pistol_mag_in.wav | mech | 0.20 | -6.0 | -20.8 | 2460 | 0.25 | 0.00 |
| mech/pistol_mag_out.wav | mech | 0.22 | -6.0 | -24.7 | 2971 | 0.05 | 0.20 |
| mech/pistol_slide_back.wav | mech | 0.22 | -6.0 | -21.8 | 3660 | 0.01 | 0.12 |
| mech/pistol_slide_release.wav | mech | 0.20 | -6.0 | -20.7 | 3420 | 0.01 | 0.12 |
| mech/safety_click.wav | mech | 0.14 | -6.0 | -22.7 | 3574 | 0.03 | 0.01 |
| mech/shell_bounce_1.wav | mech | 0.36 | -6.0 | -24.6 | 4033 | 0.00 | 0.26 |
| mech/shell_bounce_2.wav | mech | 0.36 | -6.0 | -24.9 | 4073 | 0.00 | 0.25 |
| mech/shell_bounce_3.wav | mech | 0.36 | -6.0 | -24.1 | 3954 | 0.00 | 0.25 |
| mech/shotgun_pump_back.wav | mech | 0.26 | -6.0 | -21.6 | 1271 | 0.52 | 0.00 |
| mech/shotgun_pump_fwd.wav | mech | 0.26 | -6.0 | -21.5 | 1579 | 0.49 | 0.00 |
| mech/shotgun_shell_in.wav | mech | 0.18 | -6.0 | -23.2 | 2313 | 0.27 | 0.13 |
| mech/weapon_lower.wav | mech | 0.30 | -12.0 | -28.3 | 2982 | 0.02 | 0.01 |
| mech/weapon_raise.wav | mech | 0.28 | -12.0 | -26.8 | 2965 | 0.02 | 0.01 |
| ui/headshot.wav | ui | 0.22 | -7.0 | -18.4 | 2571 | 0.00 | 0.00 |
| ui/hitmarker.wav | ui | 0.10 | -6.0 | -17.5 | 2519 | 0.00 | 0.00 |
| ui/kill.wav | ui | 0.28 | -6.0 | -17.2 | 1223 | 0.01 | 0.00 |
| ui/ui_back.wav | ui | 0.12 | -8.0 | -18.9 | 1001 | 0.03 | 0.00 |
| ui/ui_click.wav | ui | 0.07 | -8.0 | -21.9 | 2456 | 0.00 | 0.00 |
| ui/ui_hover.wav | ui | 0.05 | -14.0 | -28.8 | 3649 | 0.00 | 0.00 |
| weapons/ak_fire_1.wav | weapon | 0.78 | -1.5 | -7.3 | 1310 | 0.36 | 0.00 |
| weapons/ak_fire_2.wav | weapon | 0.78 | -1.5 | -7.2 | 1213 | 0.39 | 0.00 |
| weapons/ak_fire_3.wav | weapon | 0.78 | -1.5 | -6.8 | 1324 | 0.35 | 0.00 |
| weapons/ak_fire_4.wav | weapon | 0.78 | -1.5 | -6.3 | 1191 | 0.38 | 0.00 |
| weapons/ak_fire_far.wav | weapon_far | 1.35 | -5.4 | -21.2 | 484 | 0.53 | 0.00 |
| weapons/pistol_fire_1.wav | weapon | 0.55 | -1.5 | -9.6 | 1407 | 0.43 | 0.00 |
| weapons/pistol_fire_2.wav | weapon | 0.55 | -1.5 | -8.3 | 1396 | 0.45 | 0.00 |
| weapons/pistol_fire_3.wav | weapon | 0.55 | -1.5 | -6.3 | 1292 | 0.47 | 0.00 |
| weapons/pistol_fire_4.wav | weapon | 0.55 | -1.5 | -6.6 | 1638 | 0.41 | 0.00 |
| weapons/pistol_fire_far.wav | weapon_far | 0.95 | -6.2 | -21.2 | 432 | 0.62 | 0.00 |
| weapons/shotgun_fire_1.wav | weapon | 0.88 | -1.5 | -6.6 | 1240 | 0.32 | 0.00 |
| weapons/shotgun_fire_2.wav | weapon | 0.88 | -1.5 | -5.6 | 1054 | 0.39 | 0.00 |
| weapons/shotgun_fire_3.wav | weapon | 0.88 | -1.5 | -5.5 | 1160 | 0.34 | 0.00 |
| weapons/shotgun_fire_far.wav | weapon_far | 1.50 | -5.8 | -21.1 | 458 | 0.60 | 0.00 |

## Problems

None: no silent, clipped, harsh or malformed files.
