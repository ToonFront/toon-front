#!/usr/bin/env python3
"""Puts the page footer (privacy, terms, contact, how to report) into a web build and checks every link of it.

usage: python3 tools/web/add_footer.py build_web

Copies tools/web/legal/*.html to <build>/legal/, inserts tools/web/footer.html just before </body> of <build>/index.html
(once: a second run changes nothing), then checks that each href in the footer names a file of the build.
Exit 0 = the footer is in and every link resolves; 1 = a link is broken or the page has no </body>.
"""
import pathlib
import re
import shutil
import sys

HERE = pathlib.Path(__file__).resolve().parent
MARK = 'id="tf-footer"'


def main(build: pathlib.Path) -> int:
    page = build / "index.html"
    if not page.is_file():
        print(f"add_footer.py: no {page}", file=sys.stderr)
        return 1
    (build / "legal").mkdir(exist_ok=True)
    for src in sorted((HERE / "legal").glob("*.html")):
        shutil.copyfile(src, build / "legal" / src.name)
    text = page.read_text(encoding="utf-8")
    snippet = (HERE / "footer.html").read_text(encoding="utf-8")
    if MARK not in text:
        at = text.rfind("</body>")
        if at < 0:
            print("add_footer.py: index.html has no </body>", file=sys.stderr)
            return 1
        text = text[:at] + snippet + text[at:]
        page.write_text(text, encoding="utf-8")
    footer = text[text.find("<footer " + MARK):]
    footer = footer[:footer.find("</footer>")]
    links = re.findall(r'href="([^"]+)"', footer)
    broken = [h for h in links if not (build / h).is_file()]
    if not links or broken:
        print(f"add_footer.py: footer links that do not resolve in {build}: {broken or 'none found'}", file=sys.stderr)
        return 1
    print(f"add_footer.py: footer in {page}, {len(links)} links resolve: {', '.join(links)}")
    return 0


if __name__ == "__main__":
    sys.exit(main(pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "build_web")))
