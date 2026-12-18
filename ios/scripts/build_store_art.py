"""App Store header (3840x1646) and search results (3840x2560) images, zh-Hant.

Usage: python3 -I ios/scripts/build_store_art.py <flatten-binary>
flatten-binary is ios/scripts/flatten_png.swift compiled (swiftc -O -o /tmp/flatten ios/scripts/flatten_png.swift).
Renders with headless Chrome. Layout follows 有影's (~/code/uiann/scripts/build_store_art.py).

The look comes from the app icon: a dark panel where caption lines run as pills and a mango
playhead crosses them, next to the app's cream canvas. Key art stays in Apple's safe areas:
header 1646x661 at (1097,493), search 2168x1030 at (836,765).
"""
import pathlib, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent.parent
FLATTEN = sys.argv[1]
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
CREAM, MANGO, INK, PILL, AMBER = "#F6F1E7", "#F2C159", "#161616", "#F4F1EB", "#A0660E"
SHOTS = ROOT / "docs/app-store/screenshots/zh-Hant"

BASE = f"""<!doctype html><meta charset=utf-8><style>
*{{box-sizing:border-box;margin:0}}
body{{background:{CREAM};color:{INK};font-family:-apple-system,'PingFang TC';font-weight:600;overflow:hidden;position:relative}}
.a{{position:absolute}}
.panel{{position:absolute;overflow:hidden;background:linear-gradient(135deg,#2C2C2C,#161616 45%,#060606)}}
.pill{{position:absolute;border-radius:999px;display:flex;align-items:center;padding:0 64px;white-space:nowrap;letter-spacing:4px}}
.head{{position:absolute;border-radius:50%;background:{MANGO}}}
.bar{{position:absolute;border-radius:999px;background:{MANGO}}}
.phone{{position:absolute;background:linear-gradient(115deg,#5d5f63,#1d1e20 12%,#0b0b0c 50%,#1d1e20 88%,#6b6d71);box-shadow:70px 90px 0 rgba(160,102,14,.14)}}
.phone .bez{{position:absolute;background:#000}} .phone img{{position:absolute;display:block}}
.key{{position:absolute;background:#2a2b2e;border-radius:8px}}
</style>"""

# Real caption lines from the demo projects used for the screenshots.
LINES = ["哈囉大家好", "今天帶大家", "來逛饒河夜市", "第一站是排隊", "名店胡椒餅", "外皮酥脆",
         "咬下去肉汁", "直接流出來", "這個週末我們", "開車到花蓮", "先去七星潭看海", "今天天氣超好"]


def panel(x, y, w, h, playhead_x, seed=0, active=1):
    """A dark panel of caption pairs drawn like the icon's 上: a short line above a long one,
    with a mango playhead crossing them. Pair `active` is drawn in mango."""
    out, top, k = "", 110, 0
    widths = [(300, 620), (380, 700), (260, 560), (340, 660), (420, 720), (300, 600)]
    while top < h:
        short, long = widths[(k + seed) % len(widths)]
        shift = ((k + seed) * 83) % 140
        colour = MANGO if k == active else PILL
        out += f"<div class=pill style='left:{playhead_x + 50}px;top:{top}px;height:84px;width:{short}px;background:{colour}'></div>"
        out += f"<div class=pill style='left:{playhead_x - 230 + shift}px;top:{top + 124}px;height:84px;width:{long}px;background:{colour}'></div>"
        top, k = top + 380, k + 1
    out += f"<div class=bar style='left:{playhead_x - 22}px;top:0;width:44px;height:{h}px;background:{MANGO}'></div>"
    return f"<div class=panel style='left:{x}px;top:{y}px;width:{w}px;height:{h}px'>{out}</div>"


def header():
    return BASE + f"""<body style='width:3840px;height:1646px'>
{panel(0, 0, 1000, 1646, 330, seed=0, active=1)}
{panel(2840, 0, 1000, 1646, 380, seed=3, active=2)}
<div class=a style='left:1097px;top:493px;width:1646px;height:661px;text-align:center;white-space:nowrap'>
<div class=a style='left:0;right:0;top:-60px;font-size:440px;line-height:440px;font-weight:700;letter-spacing:30px'>上好</div>
<div class=a style='left:0;right:0;top:430px;font-size:96px;line-height:120px;color:#8a8070;font-weight:600'>siōng-hó</div>
<div class=a style='left:0;right:0;top:575px;font-size:110px;line-height:130px'>精準上好台灣華語字幕</div></div>"""


def phone(shot, x, y, w, tilt):
    edge, bez = round(w * .012), round(w * .034)
    h = round((w - 2 * bez) * 2868 / 1320) + 2 * bez
    r = round(w * .165)
    keys = "".join(f"<i class=key style='{side}:-9px;top:{int(h * a)}px;width:14px;height:{int(h * b)}px'></i>"
                   for side, a, b in (("left", .17, .035), ("left", .235, .065), ("left", .315, .065), ("right", .255, .1)))
    return (f"<div class=phone style='left:{x}px;top:{y}px;width:{w}px;height:{h}px;border-radius:{r}px;transform:rotate({tilt}deg)'>{keys}"
            f"<div class=bez style='inset:{edge}px;border-radius:{r - edge}px'></div>"
            f"<img src='{shot.as_uri()}' style='left:{bez}px;top:{bez}px;width:{w - 2 * bez}px;border-radius:{r - bez}px'></div>")


def search():
    return BASE + f"""<body style='width:3840px;height:2560px'>
{panel(3060, 0, 780, 2560, 260, seed=1, active=4)}
{phone(SHOTS / "02-editor.png", 2080, 300, 1080, 6)}
<div class=a style='left:836px;top:765px;width:1200px;height:1030px;white-space:nowrap'>
<div class=a style='left:0;top:20px;font-size:200px;line-height:250px;font-weight:700'>逐字對時間<br>斷行不拆詞<br>匯出 <span style='color:{AMBER}'>SRT</span></div>
<div class=a style='left:0;top:860px;font-size:86px;line-height:110px;color:#5a5346'>影片剪好，字幕交給上好</div></div>"""


out = ROOT / "docs/app-store/creative/zh-Hant"
out.mkdir(parents=True, exist_ok=True)
for name, html, size in (("header", header(), (3840, 1646)), ("search-results", search(), (3840, 2560))):
    with tempfile.TemporaryDirectory() as tmp:
        page = pathlib.Path(tmp) / "page.html"
        page.write_text(html, encoding="utf-8")
        target = out / f"{name}.png"
        subprocess.run([CHROME, "--headless=new", f"--user-data-dir={tmp}/profile", "--allow-file-access-from-files", "--hide-scrollbars",
                        "--force-device-scale-factor=1", f"--window-size={size[0]},{size[1]}", "--virtual-time-budget=5000",
                        f"--screenshot={target}", page.as_uri()], check=True, capture_output=True, timeout=120)
        subprocess.run([FLATTEN, str(target)], check=True)
