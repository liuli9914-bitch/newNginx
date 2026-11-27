"""Render a standalone city directory from the files next to this script."""

import base64
import json
import sys
from html import escape
from pathlib import Path
from string import Template
from urllib.parse import quote, urlsplit

ROOT = Path(__file__).resolve().parent
CATEGORIES = ("transit", "public", "culture", "news")
ICON_PATHS = {
    "atlas": '<path d="m2 5 6-2 8 3 6-2v15l-6 2-8-3-6 2zM8 3v15m8-12v15"/>',
    "bookmark": '<path d="M6 4.5A1.5 1.5 0 0 1 7.5 3h9A1.5 1.5 0 0 1 18 4.5V21l-6-4-6 4z"/>',
    "clock": '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3.5 2"/>',
    "pin": '<path d="M19 10c0 5.3-7 11-7 11S5 15.3 5 10a7 7 0 1 1 14 0Z"/><circle cx="12" cy="10" r="2"/>',
    "search": '<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 5 5"/>',
    "transit": '<rect x="5" y="3" width="14" height="15" rx="3"/><path d="M5 11h14M12 4v6M8 18l-2.5 3M16 18l2.5 3M8 20h8"/><path d="M8.5 14.5h.1m6.8 0h.1"/>',
    "public": '<path d="m3 8 9-5 9 5v2H3zM5 20h14M3 22h18M6 11v7m4-7v7m4-7v7m4-7v7"/>',
    "culture": '<path d="M3 5c3.5-.4 6.2.2 9 2 2.8-1.8 5.5-2.4 9-2v13c-3.5-.4-6.2.2-9 2-2.8-1.8-5.5-2.4-9-2zM12 7v13"/>',
    "news": '<path d="M3 4h15v15a2 2 0 0 0 4 0V8h-4M3 4v15a2 2 0 0 0 2 2h15M6 8h8M6 12h3v3H6zm6 0h3m-3 3h3"/>',
}


def read(name):
    return (ROOT / name).read_text(encoding="utf-8")


def icon(name):
    return f'<svg class="icon" aria-hidden="true" focusable="false"><use href="#i-{name}"/></svg>'


def tile(group):
    return f'<span class="tile">{icon(group)}</span>'


def render(region, language):
    region = region.upper()
    lang = language.lower()
    if region not in {"US", "JP", "HK", "DE", "TW", "SG"}:
        raise ValueError(f"Unsupported region {region}")
    if lang not in ({"-", "en", "zh-hant"} if region == "SG" else {"-"}):
        raise ValueError(f"Unsupported language {language} for {region}")
    variant = "SG-ZH" if region == "SG" and lang == "zh-hant" else region
    labels = json.loads(read("locales.json"))[variant]
    directory = json.loads(read("directory.json"))[variant]
    page = {key: escape(value) for key, value in labels.items()}
    quick_links, filters, groups = [], [], []
    for group in CATEGORIES:
        entries = directory[group]
        name = page[group]
        filters.append(f'<button type="button" value="{group}" aria-pressed="false">{name}</button>')
        rows = []
        for index, (label, description, url) in enumerate(entries):
            address = urlsplit(url)
            if address.scheme != "https" or not address.hostname:
                raise ValueError(f"Invalid destination for {label}")
            text, href = escape(label), escape(url, quote=True)
            if index == 0:
                hostname = escape(address.hostname.removeprefix("www."))
                quick_links.append(f'<a class="quick-link {group}" href="{href}">{tile(group)}'
                                   f'<span class="quick-copy"><strong>{text}</strong><small>{hostname}</small></span></a>')
            rows.append(f'<li class="item"><a class="item-link" href="{href}"><span class="link-copy">'
                        f'<strong>{text}</strong> <small>{escape(description)}</small></span></a>'
                        f'<button class="mark" type="button" aria-label="{page["save"]} · {text}" hidden>'
                        f'{icon("bookmark")}</button></li>')
        groups.append(f'<section class="panel {group}" data-group="{group}" aria-labelledby="group-{group}">'
                      f'<div class="panel-head">{tile(group)}<h3 id="group-{group}">{name}</h3></div>'
                      f'<ul>{"".join(rows)}</ul></section>')
    symbols = "".join(f'<symbol id="i-{name}" viewBox="0 0 24 24">{path}</symbol>' for name, path in ICON_PATHS.items())
    page.update({f"icon_{name}": icon(name) for name in ICON_PATHS})
    js_strings = {key: labels[key] for key in ("remove", "save", "saved", "directory", "zone")}
    js_strings["cityKey"] = region
    favicon = ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32">'
               '<rect width="32" height="32" rx="8" fill="#c7f36b"/>'
               f'<g transform="translate(4 4)" fill="none" stroke="#173323" stroke-width="1.8" '
               f'stroke-linejoin="round">{ICON_PATHS["atlas"]}</g></svg>')
    page.update(symbols=f'<svg class="sprite" aria-hidden="true"><defs>{symbols}</defs></svg>',
                favicon="data:image/svg+xml," + quote(favicon, safe=""),
                hero=base64.b64encode((ROOT / "art" / f"{region}.webp").read_bytes()).decode("ascii"),
                location_label=page["country"] if page["city"] == page["country"] else
                f'{page["country"]} <span>·</span> {page["city"]}',
                link_count=sum(len(directory[group]) for group in CATEGORIES),
                quick_links="".join(quick_links), filters="".join(filters), groups="".join(groups),
                js_strings=json.dumps(js_strings, ensure_ascii=False).replace("<", "\\u003c"),
                styles=read("style.css"), javascript=read("navigation.js"))
    return Template(read("template.html")).substitute(page)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("Usage: python3 render.py REGION LANGUAGE OUTPUT")
    try:
        output = render(sys.argv[1], sys.argv[2])
    except ValueError as error:
        sys.exit(str(error))
    Path(sys.argv[3]).write_bytes(output.encode("utf-8"))
