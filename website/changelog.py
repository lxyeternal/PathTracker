#!/usr/bin/env python3
"""Builds changelog.html and changelog-en.html from the repository's CHANGELOG.md and
CHANGELOG_en.md, so the site's changelog always matches GitHub's. deploy.sh runs it."""
import html
import re
from pathlib import Path

SITE = Path(__file__).resolve().parent
ROOT = SITE.parent

PAGES = [
    dict(source="CHANGELOG.md", out="changelog.html", lang="zh-Hans", other="changelog-en.html",
         other_label="English", title="更新日志", home="index.html", home_label="漫迹 Waytrace",
         lead="每个版本新增、调整和修复了什么，最新的在最上面。",
         description="漫迹 Waytrace 每个版本新增、调整和修复了什么。",
         earlier="更早的版本", groups={"新增": "added", "调整": "changed", "修复": "fixed"},
         footer='<a href="index.html">首页</a><a href="privacy.html">隐私政策</a>'
                '<a href="https://github.com/lxyeternal/PathTracker/issues" target="_blank" rel="noopener">问题反馈</a>'),
    dict(source="CHANGELOG_en.md", out="changelog-en.html", lang="en", other="changelog.html",
         other_label="简体中文", title="Changelog", home="index.html", home_label="Waytrace",
         lead="What each version added, changed and fixed, newest first.",
         description="What each version of Waytrace added, changed and fixed.",
         earlier="Earlier versions", groups={"New": "added", "Added": "added", "Changed": "changed", "Fixed": "fixed"},
         footer='<a href="index.html">Home</a><a href="privacy.html">Privacy Policy</a>'
                '<a href="https://github.com/lxyeternal/PathTracker/issues" target="_blank" rel="noopener">Feedback</a>'),
]

# Versions shown open; older ones fold away.
OPEN = 2


def inline(text: str) -> str:
    """Bold, links and code in one line of Markdown, escaped for HTML."""
    out, last = [], 0
    for m in re.finditer(r"\*\*(.+?)\*\*|\[([^\]]+)\]\(([^)]+)\)|`([^`]+)`", text):
        out.append(html.escape(text[last:m.start()], quote=False))
        if m.group(1) is not None:
            out.append(f"<b>{inline(m.group(1))}</b>")
        elif m.group(2) is not None:
            out.append(f'<a href="{html.escape(m.group(3))}" target="_blank" rel="noopener">{html.escape(m.group(2), quote=False)}</a>')
        else:
            out.append(f"<code>{html.escape(m.group(4), quote=False)}</code>")
        last = m.end()
    out.append(html.escape(text[last:], quote=False))
    return "".join(out)


def versions(markdown: str):
    """[(title, [(group or None, [lines])])] from the ## sections, skipping the file's own header."""
    result = []
    for block in re.split(r"^## ", markdown, flags=re.M)[1:]:
        title, _, body = block.partition("\n")
        groups, current = [], None
        for line in body.splitlines():
            line = line.rstrip()
            if not line or line == "---":
                continue
            heading = re.fullmatch(r"\*\*(.+?)\*\*", line)
            if heading:
                current = (heading.group(1), [])
                groups.append(current)
                continue
            if current is None:
                current = (None, [])
                groups.append(current)
            current[1].append(line)
        result.append((title.strip(), groups))
    return result


def render_version(title, groups, page, index):
    name, _, status = title.partition(" · ")
    items = []
    for group, lines in groups:
        if group:
            kind = page["groups"].get(group, "other")
            items.append(f'<h3 class="{kind}">{html.escape(group)}</h3>')
        bullets = [l[2:] for l in lines if l.startswith("- ")]
        prose = [l for l in lines if not l.startswith("- ")]
        items += [f"<p>{inline(p)}</p>" for p in prose]
        if bullets:
            items.append("<ul>" + "".join(f"<li>{inline(b)}</li>" for b in bullets) + "</ul>")
    head = (f'<span class="v">{html.escape(name)}</span>'
            + (f'<span class="when">{html.escape(status)}</span>' if status else ""))
    anchor = "v" + re.sub(r"[^0-9a-z]+", "-", name.lower()).strip("-")
    body = "\n".join(items)
    if index < OPEN:
        return f'<section class="version" id="{anchor}"><h2>{head}</h2>\n{body}\n</section>'
    return (f'<details class="version" id="{anchor}"><summary><h2>{head}</h2></summary>\n'
            f'{body}\n</details>')


def render(page):
    markdown = (ROOT / page["source"]).read_text(encoding="utf-8")
    all_versions = versions(markdown)
    sections = [render_version(t, g, page, i) for i, (t, g) in enumerate(all_versions)]
    if len(sections) > OPEN:
        sections.insert(OPEN, f'<p class="earlier">{html.escape(page["earlier"])}</p>')
    return TEMPLATE.format(
        lang=page["lang"], title=html.escape(page["title"]), home=page["home"],
        home_label=html.escape(page["home_label"]), other=page["other"],
        other_label=html.escape(page["other_label"]), lead=html.escape(page["lead"]),
        description=html.escape(page["description"]), out=page["out"],
        versions="\n\n".join(sections), footer=page["footer"], out_source=page["source"])


TEMPLATE = """<!doctype html>
<!-- Built from {out_source} by changelog.py; edit the Markdown, not this file. -->
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>{title} · {home_label}</title>
<meta name="description" content="{description}">
<meta name="theme-color" content="#0b0d1a">
<link rel="canonical" href="https://waytrace.cn/{out}">
<link rel="icon" href="images/icon.png">
<link rel="apple-touch-icon" href="images/icon.png">
<style>
  :root {{
    --night: #0b0d1a; --ink: #f5f5f7; --muted: #a3a6bf; --line: rgba(255,255,255,.08);
    --warm: #ff9f0a; --gold: #ffd60a; --teal: #30d5c8; --rose: #ff6b8b;
    --serif: "Songti SC", "STSong", "Noto Serif SC", "Source Han Serif SC", serif;
    --sans: -apple-system, BlinkMacSystemFont, "PingFang SC", "Hiragino Sans GB", "Helvetica Neue", sans-serif;
  }}
  * {{ box-sizing: border-box; }}
  html {{ -webkit-text-size-adjust: 100%; }}
  body {{ margin: 0; color: var(--ink); font: 16px/1.75 var(--sans);
    background: radial-gradient(1000px 600px at 80% -10%, #1d2550 0%, transparent 60%), var(--night); background-attachment: fixed; }}
  a {{ color: inherit; }}
  :focus-visible {{ outline: 2px solid var(--gold); outline-offset: 3px; border-radius: 6px; }}
  .top {{ max-width: 780px; margin: 0 auto; padding: 22px 24px 0; display: flex; align-items: center; justify-content: space-between; }}
  .brand {{ display: flex; align-items: center; gap: 10px; text-decoration: none; font-weight: 600; letter-spacing: .5px; }}
  .brand img {{ width: 30px; height: 30px; border-radius: 8px; }}
  .switch {{ font-size: 14px; color: var(--muted); text-decoration: none; padding: 6px 14px; border: 1px solid rgba(255,255,255,.2); border-radius: 999px; }}
  .switch:hover {{ color: var(--ink); background: rgba(255,255,255,.06); }}
  main {{ max-width: 780px; margin: 0 auto; padding: 56px 24px 40px; }}
  h1 {{ font: 700 clamp(40px, 7vw, 60px)/1.1 var(--serif); letter-spacing: 2px; margin: 0 0 14px; }}
  .lead {{ color: var(--muted); font-size: 18px; margin: 0 0 44px; text-wrap: pretty; }}
  .version {{ border-top: 1px solid var(--line); padding: 30px 0 18px; }}
  h2 {{ display: flex; align-items: baseline; gap: 14px; flex-wrap: wrap; margin: 0 0 6px; }}
  h2 .v {{ font: 700 28px/1.2 var(--serif); letter-spacing: 1px; }}
  h2 .when {{ font: 500 14px/1 var(--sans); color: var(--muted); }}
  section.version:first-of-type h2 .when {{ color: var(--gold); }}
  h3 {{ display: flex; align-items: center; gap: 9px; font-size: 13px; letter-spacing: 2px; color: var(--muted); margin: 22px 0 6px; font-weight: 600; }}
  h3::before {{ content: ""; width: 7px; height: 7px; border-radius: 50%; background: var(--muted); }}
  h3.added::before {{ background: var(--warm); box-shadow: 0 0 10px var(--warm); }}
  h3.changed::before {{ background: var(--teal); box-shadow: 0 0 10px var(--teal); }}
  h3.fixed::before {{ background: var(--rose); box-shadow: 0 0 10px var(--rose); }}
  ul {{ margin: 0; padding: 0 0 0 1.1em; }}
  li {{ margin: 0 0 12px; color: #dcdde9; text-wrap: pretty; }}
  li::marker {{ color: rgba(255,255,255,.3); }}
  p {{ color: #dcdde9; margin: 10px 0; }}
  b {{ color: var(--ink); }}
  li a, p a {{ color: var(--gold); text-decoration: none; }}
  li a:hover, p a:hover {{ text-decoration: underline; }}
  code {{ font: 14px ui-monospace, SFMono-Regular, Menlo, monospace; background: rgba(255,255,255,.08); padding: 1px 6px; border-radius: 6px; }}
  .earlier {{ margin: 40px 0 0; font-size: 13px; letter-spacing: 2px; color: var(--muted); }}
  details.version {{ padding: 0; }}
  details.version summary {{ list-style: none; cursor: pointer; padding: 20px 0; display: flex; align-items: center; justify-content: space-between; }}
  details.version summary::-webkit-details-marker {{ display: none; }}
  details.version summary h2 {{ margin: 0; }}
  details.version summary h2 .v {{ font-size: 22px; }}
  details.version summary::after {{ content: ""; width: 9px; height: 9px; border-right: 1.6px solid var(--muted); border-bottom: 1.6px solid var(--muted); transform: rotate(45deg); transition: transform .3s; margin: 0 6px 6px 0; }}
  details.version[open] summary::after {{ transform: rotate(-135deg); margin-bottom: 0; }}
  details.version[open] {{ padding-bottom: 18px; }}
  details.version[open] > h3:first-of-type {{ margin-top: 4px; }}
  footer {{ max-width: 780px; margin: 0 auto; border-top: 1px solid var(--line); padding: 30px 24px calc(30px + env(safe-area-inset-bottom)); font-size: 14px; color: var(--muted); }}
  footer a {{ text-decoration: none; margin-right: 22px; }}
  footer a:hover {{ color: var(--ink); }}
</style>
</head>
<body>
<div class="top">
  <a class="brand" href="{home}"><img src="images/icon.png" alt="">{home_label}</a>
  <a class="switch" href="{other}">{other_label}</a>
</div>
<main>
  <h1>{title}</h1>
  <p class="lead">{lead}</p>

{versions}
</main>
<footer>{footer}</footer>
</body>
</html>
"""

if __name__ == "__main__":
    for page in PAGES:
        text = render(page)
        (SITE / page["out"]).write_text(text, encoding="utf-8")
        print(f"{page['out']} from {page['source']}")
