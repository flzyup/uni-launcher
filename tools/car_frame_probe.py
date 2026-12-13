#!/usr/bin/env python3
"""Read-only, continuously polled SurfaceFlinger probe (no input or resets).

Poll faster than the per-layer latency history rolls over; deduplicate actual
present timestamps and bound counts by device monotonic time. Static content
does not need to produce frames, so these are presentation rates, not an
animation benchmark or Flutter build/raster timings. Prints JSON to stdout.
"""
import argparse
import json
import math
import re
import shlex
import subprocess
import time

PACKAGE = 'xyz.i4o.uni.launcher'
PENDING = (1 << 63) - 1


def present_times(raw):
    result = set()
    for row in raw.splitlines():
        parts = row.split()
        if len(parts) != 3:
            continue
        try:
            stamp = int(parts[1])
        except ValueError:
            continue
        if 0 < stamp < PENDING:
            result.add(stamp)
    return result


def frame_stats(stamps, start, end):
    stamps = sorted(t for t in stamps if start <= t <= end)
    intervals = sorted((b - a) / 1e6 for a, b in zip(stamps, stamps[1:]))

    def percentile(q):
        if not intervals:
            return None
        return round(intervals[max(0, math.ceil(len(intervals) * q) - 1)], 2)

    return {
        'frames': len(stamps),
        'presentations_per_second': round(len(stamps) * 1e9 / (end - start), 2),
        'p50_interval_ms': percentile(.5),
        'p90_interval_ms': percentile(.9),
        'p95_interval_ms': percentile(.95),
        'max_interval_ms': percentile(1),
        'intervals_over_50ms': sum(v > 50.5 for v in intervals),
        'intervals_over_100ms': sum(v > 100.5 for v in intervals),
    }


def compact_state(raw):
    state = json.loads(raw[raw.index('{'):])
    media = state.get('media', {})
    speed = state.get('vehicle', {}).get('fields', {}).get('speed', {})
    return {
        'desktopSelected': state.get('desktopSelected'),
        'speed': {k: speed.get(k) for k in ('valid', 'value', 'unit')},
        'media': {k: media.get(k) for k in
                  ('playing', 'source', 'durationMs', 'positionMs')},
        'mapViews': state.get('mapViews'),
        'audioSpectrum': {k: v for k, v in state.get('audioSpectrum', {}).items()
                          if k in ('clients', 'activeConsumers', 'captureHz',
                                   'frames', 'running')},
        'globalDock': {k: v for k, v in state.get('globalDock', {}).items()
                       if k in ('visible', 'rendering', 'panelRendering',
                                'liveFlutterEngines', 'panelWindowAttached')},
    }


def cpu_snapshot(raw):
    total = None
    cores = 0
    threads = {}
    for line in raw.splitlines():
        if line.startswith('cpu '):
            total = sum(map(int, line.split()[1:9]))
        elif re.match(r'^cpu\d+ ', line):
            cores += 1
        elif re.match(r'^\d+ \(', line):
            end = line.rfind(')')
            tid = int(line.split()[0])
            tail = line[end + 2:].split()
            threads[tid] = (line[line.index('(') + 1:end],
                            int(tail[11]) + int(tail[12]))
    return total, cores, threads


def cpu_stats(before, after):
    total0, cores0, threads0 = before
    total1, cores1, threads1 = after
    if total0 is None or total1 is None or not cores1 or cores0 != cores1:
        return {'unavailable': True}
    budget = (total1 - total0) / cores1
    if budget <= 0:
        return {'unavailable': True}
    changes = [(name, (ticks - threads0[tid][1]) / budget * 100, tid)
               for tid, (name, ticks) in threads1.items() if tid in threads0]
    return {
        'cores': cores1,
        'one_core_equals_percent': 100,
        'surviving_thread_cpu_percent': round(sum(x[1] for x in changes), 2),
        'threads': [{'name': name, 'tid': tid, 'cpu_percent': round(pct, 2)}
                    for name, pct, tid in
                    sorted(changes, key=lambda x: x[1], reverse=True)[:12]],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', required=True)
    parser.add_argument('--seconds', type=float, default=15)
    parser.add_argument('--period', type=float, default=.65)
    args = parser.parse_args()
    if args.seconds <= 0 or not .1 <= args.period <= 1:
        parser.error('seconds must be positive; period must be between .1 and 1s')

    def adb(*words):
        return subprocess.run(
            ['adb', '-s', args.serial, *words], check=True,
            capture_output=True, text=True, timeout=12).stdout

    def uptime():
        return int(float(adb('shell', 'cat /proc/uptime').split()[0]) * 1e9)

    def state():
        return compact_state(adb('shell', 'dumpsys activity '
                                   + PACKAGE + '/.MainActivity --uni-state'))

    pid = int(adb('shell', 'pidof ' + PACKAGE).split()[0])

    def cpu():
        return cpu_snapshot(adb('shell',
                            'cat /proc/stat /proc/' + str(pid) + '/task/*/stat'))

    layers = [line.strip() for line in
              adb('shell', 'dumpsys SurfaceFlinger --list').splitlines()
              if (line.startswith('SurfaceView - ') and
                  (PACKAGE in line or 'com.autonavi.amapautp.yh/' in line))
              or line.strip() == 'UNI Global Dock#0']
    if not layers:
        raise RuntimeError('No matching surfaces; verify device and visible app')
    shell = '\n'.join('echo __LAYER_' + str(i) + '__; '
                      + 'dumpsys SurfaceFlinger --latency ' + shlex.quote(layer)
                      for i, layer in enumerate(layers))
    samples = {layer: set() for layer in layers}
    previous = {layer: set() for layer in layers}
    overruns = {layer: 0 for layer in layers}
    max_poll_ms = 0
    polls = 0
    start_state = state()
    before_cpu = cpu()
    log_from = adb('shell', "date '+%m-%d %H:%M:%S.000'").strip()
    start = uptime()
    started = time.monotonic()
    next_poll = started
    last_poll = started
    while True:
        now = time.monotonic()
        max_poll_ms = max(max_poll_ms, (now - last_poll) * 1000)
        last_poll = now
        raw = adb('shell', shell)
        for i, layer in enumerate(layers):
            marker = '__LAYER_' + str(i) + '__'
            section = raw.split(marker, 1)[1].split('__LAYER_', 1)[0]
            current = present_times(section)
            old = previous[layer]
            if (len(current) >= 120 and old and current
                    and min(current) > max(old)):
                overruns[layer] += 1
            samples[layer].update(current)
            previous[layer] = current
        polls += 1
        if time.monotonic() - started >= args.seconds:
            break
        next_poll += args.period
        time.sleep(max(0, min(next_poll, started + args.seconds)
                           - time.monotonic()))
    end = uptime()
    after_cpu = cpu()
    logs = adb('shell', 'logcat -d -v time -T ' + shlex.quote(log_from)
               + " 'flutter:I' 'UNI/App:D' '*:S'")
    end_state = state()
    result = {
        'serial': args.serial,
        'seconds': round((end - start) / 1e9, 3),
        'polls': polls,
        'max_poll_gap_ms': round(max_poll_ms, 1),
        'start_state': start_state,
        'end_state': end_state,
        'cpu': cpu_stats(before_cpu, after_cpu),
        'diagnostic_logs': [row for row in logs.splitlines()
                            if any(key in row for key in
                                   ('UniQuality ', '快照打包耗时', '快照节流',
                                    'UniDock progress='))],
        'layers': {layer: {**frame_stats(samples[layer], start, end),
                           'possible_history_overruns': overruns[layer]}
                   for layer in layers},
        'notes': [
            'Read-only: no playback/settings/input changes or counter resets.',
            'Static content rates are not animation smoothness benchmarks.',
            'Flutter frame timings cannot be inferred from HWUI gfxinfo.',
        ],
    }
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
