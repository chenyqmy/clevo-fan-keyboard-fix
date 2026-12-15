#!/usr/bin/env python3
"""Clevo/Hasee (NH5x) userspace fan control via /dev/tuxedo_io.

Why: on this generation of Clevo machines the EC auto fan curve keeps both
fans at minimum duty (76/255) even at 83C CPU / 76C GPU (measured under full
CPU load and local LLM inference). This daemon sets fan duty from CPU/GPU
temperature every 5s with an earlier, more aggressive curve, and hands
control back to the EC on exit.

EC _DSM facts (from DSDT disassembly of this machine):
  set fan: 0x68, arg bytes = [fan1 duty, fan2 duty, fan3 duty, fan4 duty] (0-255)
  fan auto: 0x69, arg = bitmask (bit0..3 per fan); 0x0F = all fans auto.
            NOTE: arg=0 is a no-op on this BIOS (common trap).
FANINFO1 bytes LE: [fan1_duty, mid_sensor_temp, cpu_ec_temp, 0]
FANINFO2 bytes LE: [fan2_duty, 1, gpu_ec_temp, 0]

Tune the CURVE below to your liking, then restart the service:
    sudo systemctl restart clevo-fancontrol

SPDX-License-Identifier: GPL-3.0-or-later
"""
import glob, os, re, signal, subprocess, sys, time

CTL_CANDIDATES = [os.environ.get("CLEVO_CTL", ""), "/usr/local/bin/clevo_fan_ctl",
                  os.path.join(os.path.dirname(os.path.abspath(__file__)), "clevo_fan_ctl")]
CTL = next((c for c in CTL_CANDIDATES if c and os.path.exists(c)), "/usr/local/bin/clevo_fan_ctl")
INTERVAL = 5
MIN_DUTY, MAX_DUTY = 76, 255  # never below EC idle duty; 255 = max

# (temp C, duty 0-255) - general temps from max(cpu, gpu)
CURVE = [(0, 76), (45, 76), (50, 84), (55, 96), (60, 115), (65, 140),
         (70, 165), (75, 190), (80, 215), (85, 235), (90, 255), (200, 255)]

def curve_duty(t):
    for (t0, d0), (t1, d1) in zip(CURVE, CURVE[1:]):
        if t <= t1:
            if t1 == t0: return d1
            return int(round(d0 + (d1 - d0) * (t - t0) / (t1 - t0)))
    return MAX_DUTY

def readf(p):
    try:
        with open(p) as f: return f.read().strip()
    except Exception:
        return ""

def coretemp_pkg_c():
    for d in glob.glob("/sys/class/hwmon/hwmon*"):
        if readf(d + "/name") == "coretemp":
            v = readf(d + "/temp1_input")
            return int(v) // 1000 if v.lstrip("-").isdigit() else None
    return None

def faninfo():
    r = subprocess.run([CTL, "info"], capture_output=True, text=True, timeout=5)
    if r.returncode != 0:
        raise RuntimeError(f"ctl info rc={r.returncode} {r.stderr.strip()}")
    out = {}
    for line in r.stdout.splitlines():
        m = re.search(r"(FANINFO[12]).*bytesLE=\[(\d+),(\d+),(\d+),", line)
        if m:
            out[m.group(1)] = tuple(int(m.group(i)) for i in (2, 3, 4))
    if "FANINFO1" not in out or "FANINFO2" not in out:
        raise RuntimeError(f"parse failed: {r.stdout!r}")
    return out

def set_fans(duty):
    val = duty | (duty << 8) | (duty << 16)  # fan1, fan2, fan3; fan4 byte = 0
    r = subprocess.run([CTL, "set", hex(val)], capture_output=True, text=True, timeout=5)
    if r.returncode != 0:
        raise RuntimeError(f"ctl set rc={r.returncode} {r.stderr.strip()}")

def restore_auto():
    try:
        subprocess.run([CTL, "autox", "0x0F"], capture_output=True, text=True, timeout=5)
        print("clevo-fancontrol: EC auto restored (mask 0x0F)", flush=True)
    except Exception as e:
        print(f"clevo-fancontrol: auto-restore failed ({e}); "
              f"run manually: sudo {CTL} autox 0x0F", flush=True)

stop = False
def on_signal(signum, frame):
    global stop; stop = True
signal.signal(signal.SIGTERM, on_signal)
signal.signal(signal.SIGINT, on_signal)

def main():
    print(f"clevo-fancontrol: start ctl={CTL} interval={INTERVAL}s curve={CURVE}", flush=True)
    duty = MIN_DUTY; fails = 0; tick = 0
    while not stop:
        tick += 1
        try:
            fi = faninfo()
            cpu_ec = fi["FANINFO1"][2]; gpu_ec = fi["FANINFO2"][2]
            temps = [t for t in (cpu_ec, gpu_ec, coretemp_pkg_c()) if t]
            tmax = max(temps)
            target = max(MIN_DUTY, min(MAX_DUTY, curve_duty(tmax)))
            # fast up (safety), slow down (avoid fan hunting noise)
            new_duty = target if target > duty else max(target, duty - 20)
            if new_duty != duty or tick % 12 == 1:
                print(f"t={time.strftime('%H:%M:%S')} cpu_ec={cpu_ec} gpu_ec={gpu_ec} "
                      f"coretemp={coretemp_pkg_c()} tmax={tmax} duty {duty}->{new_duty}", flush=True)
            if new_duty != duty:
                set_fans(new_duty); duty = new_duty
            fails = 0
        except Exception as e:
            fails += 1
            print(f"clevo-fancontrol: error ({e}) fails={fails}", flush=True)
            if fails >= 2:  # fail-safe: full speed
                try: set_fans(MAX_DUTY); duty = MAX_DUTY
                except Exception as e2: print(f"  fail-safe set failed: {e2}", flush=True)
        for _ in range(INTERVAL):
            if stop: break
            time.sleep(1)
    restore_auto()
    print("clevo-fancontrol: stopped", flush=True)

if __name__ == "__main__":
    main()
