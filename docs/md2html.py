"""把 docs/ 里的指南（Markdown 子集）转成 HTML，再用 Edge/Chrome 无头打印成 PDF：
  python docs/md2html.py docs/M2-Docker指南.md guide.html
  msedge --headless=new --no-pdf-header-footer --print-to-pdf=M2-Docker指南.pdf file:///.../guide.html
"""
import html
import re
import sys


def inline(text):
    codes = []

    def keep(m):
        codes.append("<code>" + html.escape(m.group(1)) + "</code>")
        return "\x00%d\x00" % (len(codes) - 1)

    t = re.sub(r"`([^`]+)`", keep, text)
    t = html.escape(t, quote=False)
    t = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", t)
    t = re.sub(r"&lt;(https?://[^&\s]+)&gt;", r'<a href="\1">\1</a>', t)
    t = re.sub(r"\[([^\]]+)\]\((https?://[^)]+)\)", r'<a href="\2">\1</a>', t)
    return re.sub(r"\x00(\d+)\x00", lambda m: codes[int(m.group(1))], t)


def convert(md):
    lines = md.split("\n")
    out = []
    i = 0
    list_stack = []  # (type, indent)

    def close_lists(to_indent=-1):
        while list_stack and list_stack[-1][1] > to_indent:
            out.append("</li></%s>" % list_stack.pop()[0])

    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        indent = len(line) - len(line.lstrip(" "))

        fence = re.match(r"^(\s*)```(\w*)", line)
        if fence:
            lang = fence.group(2)
            pad = len(fence.group(1))
            code = []
            i += 1
            while i < len(lines) and not lines[i].strip().startswith("```"):
                code.append(lines[i][pad:] if lines[i][:pad].strip() == "" else lines[i])
                i += 1
            i += 1
            block = '<pre class="code"><code data-lang="%s">%s</code></pre>' % (lang, html.escape("\n".join(code)))
            if list_stack:
                out.append(block)
            else:
                out.append(block)
            continue

        if not stripped:
            i += 1
            continue

        if stripped == "---":
            close_lists()
            out.append("<hr>")
            i += 1
            continue

        h = re.match(r"^(#{1,4})\s+(.*)", stripped)
        if h:
            close_lists()
            n = len(h.group(1))
            out.append("<h%d>%s</h%d>" % (n, inline(h.group(2)), n))
            i += 1
            continue

        if stripped.startswith("|"):
            close_lists()
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                rows.append([c.strip() for c in lines[i].strip().strip("|").split("|")])
                i += 1
            head, body = rows[0], [r for r in rows[1:] if not all(re.fullmatch(r":?-+:?", c) for c in r)]
            t = ["<table><thead><tr>"] + ["<th>%s</th>" % inline(c) for c in head] + ["</tr></thead><tbody>"]
            for r in body:
                t += ["<tr>"] + ["<td>%s</td>" % inline(c) for c in r] + ["</tr>"]
            t.append("</tbody></table>")
            out.append("".join(t))
            continue

        m = re.match(r"^(\s*)([-*]|\d+\.)\s+(.*)", line)
        if m:
            kind = "ol" if m.group(2)[0].isdigit() else "ul"
            ind = len(m.group(1))
            if not list_stack or ind > list_stack[-1][1]:
                out.append("<%s>" % kind)
                list_stack.append((kind, ind))
            else:
                close_lists(ind)
                if list_stack and list_stack[-1][1] == ind:
                    out.append("</li>")
                else:
                    out.append("<%s>" % kind)
                    list_stack.append((kind, ind))
            out.append("<li>" + inline(m.group(3)))
            i += 1
            continue

        if list_stack and indent > list_stack[-1][1]:
            out.append(" " + inline(stripped))
            i += 1
            continue

        close_lists()
        para = [stripped]
        i += 1
        while i < len(lines) and lines[i].strip() and not re.match(r"^\s*([-*]|\d+\.|#|\||```)", lines[i]) and lines[i].strip() != "---":
            para.append(lines[i].strip())
            i += 1
        out.append("<p>%s</p>" % "<br>".join(inline(p) for p in para))
    close_lists()
    return "\n".join(out)


CSS = """
@page { size: A4; margin: 16mm 14mm; }
body { font-family: "Microsoft YaHei", "PingFang SC", sans-serif; font-size: 10.5pt; line-height: 1.6; color: #1d1d1f; }
h1 { font-size: 19pt; border-bottom: 2px solid #1d1d1f; padding-bottom: 6px; margin: 0 0 10px; }
h2 { font-size: 14pt; margin: 22px 0 8px; padding-top: 4px; border-top: 1px solid #ddd; break-after: avoid; }
h3 { font-size: 12pt; margin: 16px 0 6px; break-after: avoid; }
p { margin: 6px 0; }
ul, ol { margin: 4px 0 6px; padding-left: 22px; }
li { margin: 2px 0; }
code { font-family: Consolas, "Cascadia Mono", monospace; font-size: 9.5pt; background: #f0f0f2; padding: 0 3px; border-radius: 3px; }
pre.code { background: #f6f8fa; border: 1px solid #d0d7de; border-left: 4px solid #2f6fde; border-radius: 4px; padding: 8px 10px; margin: 6px 0 10px; white-space: pre-wrap; word-break: break-all; break-inside: avoid; }
pre.code code { background: none; padding: 0; font-size: 9.2pt; line-height: 1.45; }
table { border-collapse: collapse; margin: 8px 0; width: 100%; break-inside: avoid; }
th, td { border: 1px solid #ccc; padding: 4px 7px; text-align: left; vertical-align: top; }
th { background: #f0f0f2; }
hr { border: none; border-top: 1px solid #ccc; margin: 14px 0; }
a { color: #2f6fde; text-decoration: none; }
strong { color: #000; }
"""

if __name__ == "__main__":
    src, dst = sys.argv[1], sys.argv[2]
    md = open(src, encoding="utf-8").read()
    title = re.search(r"^#\s+(.*)", md, re.M).group(1)
    body = convert(md)
    doc = '<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><title>%s</title><style>%s</style></head><body>%s</body></html>' % (
        html.escape(title), CSS, body)
    open(dst, "w", encoding="utf-8").write(doc)
