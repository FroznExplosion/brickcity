"""The stop gate's numbers as a table (Docs/MineWorld.md 27).

    python tools/shots/stop_windows.py <log of a --gate=stop run>

`--gate=stop` (scenes/terrain_test.tscn) flies or walks over new ground,
stops, then prints the next 8 s in quarter-second windows. This prints one
line a second after stopping: the worst and mean frame, the GPU, the worst
frame's main-thread parts (process, draw) and the mine's tiers (near, deep,
far), and what each tier built in that second; then the gate's "while
moving" lines (main thread, slow frames).
"""
import re
import sys

WINDOW = re.compile(
    r'\[mine-stop\]\s+([\d.]+) s\s+worst\s+([\d.]+) mean\s+([\d.]+) gpu\s+([\d.]+) \| worst frame: '
    r'process\s+([\d.]+) scripts\s+([\d.]+) step\s+([\d.]+) draw\s+([\d.]+); near\s+([\d.]+) '
    r'deep\s+([\d.]+) far\s+([\d.]+).*built (\d+) far (\d+) deep (\d+)')
KEEP = ("moving, main thread", "frames over 33", "player's video", "view:", "flew", "walked", "SCRIPT ERROR")


def main(path: str) -> None:
    lines = open(path, encoding='utf-8', errors='replace').read().splitlines()
    rows = [[float(x) for x in m.groups()] for m in (WINDOW.search(l) for l in lines) if m]
    print("%5s %6s %6s %5s | worst frame: %5s %5s %5s %5s %5s | built near/far/deep" % (
        "s", "worst", "mean", "gpu", "proc", "draw", "near", "deep", "far"))
    for i in range(0, len(rows), 4):
        g = rows[i:i + 4]
        w = max(g, key=lambda r: r[1])
        print("%5.1f %6.1f %6.1f %5.1f | %12s %5.1f %5.1f %5.1f %5.1f %5.1f | %d/%d/%d" % (
            g[-1][0], w[1], sum(r[2] for r in g) / len(g), max(r[3] for r in g), "",
            w[4], w[7], w[8], w[9], w[10],
            sum(r[11] for r in g), sum(r[12] for r in g), sum(r[13] for r in g)))
    for l in lines:
        if any(k in l for k in KEEP):
            print(l.strip()[:260])


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
