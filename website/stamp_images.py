#!/usr/bin/env python3
"""Tags every images/… link in the site's pages with a short hash of the file (?v=1a2b3c4d),
so browsers holding an image for 30 days fetch it again as soon as it changes. deploy.sh runs it."""
import hashlib
import re
from pathlib import Path

SITE = Path(__file__).resolve().parent
LINK = re.compile(r'(images/[\w./-]+\.(?:jpg|jpeg|png|webp|svg|mp4))(\?v=[0-9a-f]+)?')


def tag(match):
    path = SITE / match.group(1)
    if not path.exists():
        return match.group(0)
    digest = hashlib.md5(path.read_bytes()).hexdigest()[:8]
    return f"{match.group(1)}?v={digest}"


for page in sorted(SITE.glob("*.html")):
    text = page.read_text(encoding="utf-8")
    tagged = LINK.sub(tag, text)
    if tagged != text:
        page.write_text(tagged, encoding="utf-8")
        print(f"{page.name}: image links tagged")
