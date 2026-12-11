"""Frames app screenshots for the App Store: 1320 x 2868 (6.9-inch iPhone). A headline and a
line under it on the app's own night sky, a soft light of that screen's colour behind them,
the screen below in a thin bezel.

    python3 AppStore/tools/frame.py <shots dir> <out dir> <zh|zh-Hant|en|ja>
Shots are 1.png ... 8.png in the order below; any missing are skipped."""
import os
import random
import sys
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

W, H = 1320, 2868
SRC, OUT, LANG = sys.argv[1], sys.argv[2], sys.argv[3]

CAPTIONS = {
    "zh": [
        ("全天自动记录", "放在口袋里，走过的路自己连成线"),
        ("点亮你的地球", "去过的地方，一处处亮起来"),
        ("走过的每一条路", "一周、一月、一年，叠成一张图"),
        ("入境出境，自动盖章", "一本只属于你的护照"),
        ("集齐省份印", "34 枚印章，到过就盖上"),
        ("每段旅程，自成一册", "路线、照片、去过的地方都在里面"),
        ("这一年的足迹", "把这一年去过的地方讲给你听"),
        ("签证夹", "哪张快到期，申根还能待几天"),
    ],
    "zh-Hant": [
        ("全天自動記錄", "放在口袋裡，走過的路自己連成線"),
        ("點亮你的地球", "去過的地方，一處處亮起來"),
        ("走過的每一條路", "一週、一月、一年，疊成一張圖"),
        ("入境出境，自動蓋章", "一本只屬於你的護照"),
        ("集齊省份印", "34 枚印章，到過就蓋上"),
        ("每段旅程，自成一冊", "路線、照片、去過的地方都在裡面"),
        ("這一年的足跡", "把這一年去過的地方講給你聽"),
        ("簽證夾", "哪張快到期，申根還能待幾天"),
    ],
    "ja": [
        ("一日中、自動で記録", "ポケットに入れておくだけで、道が線になる"),
        ("地球に灯りをともす", "行った場所が、ひとつずつ灯っていく"),
        ("歩いたすべての道", "一週間、一か月、一年を一枚の地図に"),
        ("入国も出国も、自動でスタンプ", "あなただけのパスポート"),
        ("省の印を集めよう", "34 の印、訪れたら押される"),
        ("旅は、それぞれ一冊に", "ルートも写真も訪れた場所も、ひとまとめ"),
        ("この一年の足あと", "一年で訪れた場所を、物語にして"),
        ("ビザホルダー", "期限の近いビザと、シェンゲンの残り日数"),
    ],
    "en": [
        ("It records itself", "In your pocket, the day draws its own line"),
        ("Light up your globe", "Everywhere you've been, one by one"),
        ("Every road you took", "A week, a month, a year on one map"),
        ("Stamped on arrival", "A passport that fills itself in"),
        ("Collect every province", "34 seals, stamped when you get there"),
        ("Trips keep themselves", "Route, photos and places in one"),
        ("Your year, as a story", "Where you went, told back to you"),
        ("Visa wallet", "What expires next, and Schengen days left"),
    ],
}
# The light behind each headline: the colour that screen is about.
GLOWS = [(64, 132, 255), (255, 176, 72), (255, 196, 92), (214, 74, 74),
         (216, 62, 48), (188, 92, 255), (255, 150, 60), (96, 150, 255)]

PINGFANG = "/System/Library/AssetsV2/com_apple_MobileAsset_Font8/86ba2c91f017a3749571a82f2c6d890ac7ffb2fb.asset/AssetData/PingFang.ttc"

def font(size, headline):
    if LANG == "zh-Hant":
        paths = ([("/System/Library/Fonts/Supplemental/Songti.ttc", 2)] if headline else []) + [
            (PINGFANG, 2), ("/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc", 0)]
    elif LANG == "ja":
        paths = ([("/System/Library/Fonts/ヒラギノ明朝 ProN.ttc", 2)] if headline else []) + [
            ("/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc", 0)]
    elif LANG == "zh":
        paths = ([("/System/Library/Fonts/Supplemental/Songti.ttc", 0), ("/System/Library/Fonts/Songti.ttc", 0)] if headline else []) + [
            ("/System/Library/Fonts/PingFang.ttc", 0), ("/System/Library/Fonts/Hiragino Sans GB.ttc", 0),
            ("/System/Library/Fonts/STHeiti Medium.ttc", 0)]
    else:
        paths = ([("/System/Library/Fonts/NewYork.ttf", 0)] if headline else []) + [("/System/Library/Fonts/SFNS.ttf", 0)]
    for path, index in paths:
        try:
            f = ImageFont.truetype(path, size, index=index)
            for name in (["Bold", "Black"] if headline else ["Regular", "Medium"]):
                try:
                    f.set_variation_by_name(name)
                    break
                except Exception:
                    pass
            return f
        except OSError:
            continue
    return ImageFont.load_default()

def sky(glow, seed):
    """Near-black, a little blue at the top, stars, and one soft light behind the headline."""
    img = Image.new("RGB", (W, H))
    d = ImageDraw.Draw(img)
    top, bottom = (12, 15, 28), (3, 3, 6)
    for y in range(H):
        t = min(1, y / 1500)
        d.line([(0, y), (W, y)], fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    light = Image.new("RGB", (W, H), (0, 0, 0))
    ImageDraw.Draw(light).ellipse([W / 2 - 620, -520, W / 2 + 620, 560], fill=tuple(int(c * 0.42) for c in glow))
    light = light.filter(ImageFilter.GaussianBlur(230))
    img = ImageChops.screen(img, light)
    stars = random.Random(seed)
    d = ImageDraw.Draw(img, "RGBA")
    for _ in range(150):
        x, y = stars.uniform(0, W), stars.uniform(0, H)
        r = stars.choice([1, 1, 1, 1.5, 2])
        d.ellipse([x - r, y - r, x + r, y + r], fill=(255, 255, 255, stars.randint(40, 150)))
    return img

def centered(draw, y, text, size, headline, fill, limit=1180):
    f = font(size, headline)
    while draw.textlength(text, font=f) > limit and size > 30:
        size -= 2
        f = font(size, headline)
    draw.text(((W - draw.textlength(text, font=f)) / 2, y), text, font=f, fill=fill)

for i, (title, line) in enumerate(CAPTIONS[LANG], start=1):
    # Only the shots present are framed, so a few can be retaken without the rest.
    if not os.path.exists(f"{SRC}/{i}.png"):
        continue
    canvas = sky(GLOWS[i - 1], i).convert("RGBA")
    d = ImageDraw.Draw(canvas)
    centered(d, 168, title, 108, True, (255, 255, 255))
    centered(d, 338, line, 52, False, (176, 180, 196))

    shot = Image.open(f"{SRC}/{i}.png").convert("RGBA")
    width = 1060
    shot = shot.resize((width, int(shot.height * width / shot.width)), Image.LANCZOS)
    radius = 110
    mask = Image.new("L", shot.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, shot.width - 1, shot.height - 1], radius=radius, fill=255)
    x, y = (W - width) // 2, 520
    # The screens are dark on a dark sky: a lit rim around a near-black bezel sets the phone apart.
    bezel = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    b = ImageDraw.Draw(bezel)
    b.rounded_rectangle([x - 17, y - 17, x + width + 17, y + shot.height + 17], radius=radius + 17, fill=(92, 96, 110, 255))
    b.rounded_rectangle([x - 14, y - 14, x + width + 14, y + shot.height + 14], radius=radius + 14, fill=(14, 14, 18, 255))
    halo = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(halo).rounded_rectangle([x - 30, y - 30, x + width + 30, y + shot.height + 30], radius=radius + 30,
                                           fill=GLOWS[i - 1] + (46,))
    canvas = Image.alpha_composite(canvas, halo.filter(ImageFilter.GaussianBlur(60)))
    canvas = Image.alpha_composite(canvas, bezel)
    canvas.paste(shot, (x, y), mask)
    canvas.convert("RGB").save(f"{OUT}/{i}.jpg", quality=90, optimize=True)
    print(f"{OUT}/{i}.jpg")
