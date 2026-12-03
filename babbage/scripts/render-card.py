#!/usr/bin/env python3
# Usage: render-card.py [--out PATH] [file]
# Renders one Babbage report card from compact JSON (file or stdin) into a standalone .html file, by default a new
# temporary file outside the worktree, and prints its absolute path for html_preview / html_render.
# Exits 0 on success, 65 on invalid JSON or card data, 64 on usage errors, 1 when the output cannot be written.
from __future__ import annotations
import argparse, html, json, os, pathlib, sys, tempfile

TONES = ("success", "warning", "destructive", "info", "muted")
TIER_RANK = {"certain": 0, "judgment": 1}
SEVERITY_RANK = {
    k: i
    for i, ks in enumerate((("critical", "blocker", "p0", "严重"), ("high", "p1", "高"), ("medium", "p2", "中"), ("low", "p3", "低")))
    for k in ks
}
# Short columns never wrap and wide text breaks anywhere above a 6em floor, so neither squeezes the other on desktop widths.
CELL_CLASS = {
    **dict.fromkeys(("wave", "track", "ticket", "status", "range", "deleted", "severity", "effort", "samples"), "nw"),
    **dict.fromkeys(("change", "review", "pending", "evidence", "recommendation", "bottleneck", "confidence", "proposal"), "w"),
    "id": "nw mono", "path": "mono",
}
# Blocks per kind: ("fields", keys) -> tiles; ("table", data key, heading key, columns); ("boxes", data key, heading
# keys, detail keys); ("groups", data key, columns) -> one table per tier and category with `excerpt` detail rows.
KINDS = {
    "candidates": (("table", "rows", None, ("wave", "track", "ticket", "change", "deps", "status")),),
    "board": (
        ("fields", ("tower", "batch", "base", "routing")),
        ("table", "rows", None, ("wave", "track", "ticket", "change", "status", "review", "pending")),
    ),
    "closeout": (("boxes", "items", ("track", "ticket", "pr"), ("change", "overlap", "gate", "reviews", "takeover", "pending")),),
    "visual": (("boxes", "items", ("title", "ticket", "spec"), ("changes", "ticket_changes", "issues")),),
    "cleanup": (("groups", "rows", ("id", "path", "range", "deleted", "evidence", "recommendation")),),
    "retro": (
        ("table", "execution", "h_execution", ("model", "effort", "samples", "first_pass", "rework", "stops", "role_fit")),
        ("table", "review", "h_review", ("pair", "samples", "scores", "tally", "defense", "fp")),
        ("table", "bottlenecks", "h_bottlenecks", ("severity", "layer", "bottleneck", "confidence", "proposal")),
    ),
}
LABELS = {
    "en": {
        "wave": "Wave", "track": "Track", "ticket": "Ticket", "change": "Change", "deps": "Deps / Blockers",
        "status": "Status", "tower": "Tower", "batch": "Batch", "base": "Base", "routing": "Routing", "review": "Review",
        "pending": "Pending", "gate": "Gate", "reviews": "Review Scores", "takeover": "Takeover",
        "changes": "Visible Changes", "issues": "Issues", "id": "ID", "path": "Path", "range": "Lines",
        "deleted": "Deleted", "evidence": "Evidence", "recommendation": "Recommendation",
        "h_execution": "Execution Efficiency", "model": "Model ID", "effort": "Effort", "samples": "Samples (n)",
        "first_pass": "First-Pass Gate", "rework": "Rework Rounds", "stops": "Stops & Repeats", "role_fit": "Role Fit",
        "h_review": "Review Efficiency", "pair": "Author / Reviewer", "scores": "Review Scores", "tally": "Review Tally",
        "defense": "Excessive Defense", "fp": "False Positives & Misses", "h_bottlenecks": "Bottleneck Overview",
        "severity": "Severity", "layer": "Layer", "bottleneck": "Bottleneck", "confidence": "Evidence & Confidence",
        "proposal": "Proposal & Verification", "co_dispatch": "Co-dispatch",
        "overlap": "Overlap Files", "ticket_changes": "Per-Ticket Changes",
    },
    "zh": {
        "wave": "波次", "track": "轨道", "ticket": "票号", "change": "改动", "deps": "依赖/阻塞", "status": "状态",
        "tower": "塔台代际", "batch": "批次状态", "base": "基准", "routing": "路由摘要", "review": "评审",
        "pending": "待决项", "gate": "门禁", "reviews": "双审分数与依据", "takeover": "接管状态",
        "changes": "实际可见变化", "issues": "问题", "id": "ID", "path": "路径", "range": "行范围", "deleted": "删除行数",
        "evidence": "证据", "recommendation": "建议", "h_execution": "执行效率", "model": "模型 ID", "effort": "Effort",
        "samples": "样本数 (n)", "first_pass": "首轮门禁", "rework": "返工轮次", "stops": "停顿与重复",
        "role_fit": "角色匹配", "h_review": "评审效率", "pair": "作者 / 评审", "scores": "评审分数", "tally": "评审计数",
        "defense": "过度防御", "fp": "误报与漏报", "h_bottlenecks": "瓶颈总览", "severity": "严重度", "layer": "层级",
        "bottleneck": "瓶颈", "confidence": "证据与置信度", "proposal": "提案与验证", "co_dispatch": "合车",
        "overlap": "重叠核心文件", "ticket_changes": "逐票改动点",
    },
}
# Theme variables come from the html_render host; html and body stay unstyled, and tables fold into labeled blocks
# on narrow and phone widths.
CSS = """
*,*::before,*::after{box-sizing:border-box}
.card{display:grid;grid-template-columns:minmax(0,1fr);gap:16px;font-size:14px;line-height:1.5;overflow-wrap:anywhere}
.card h3{margin:0;font-size:14px;font-weight:600}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(140px,1fr));gap:8px}
.tile,.box{min-width:0;border:1px solid var(--border);border-radius:var(--radius);padding:8px 12px}
.tile b{display:block;font-size:12px;font-weight:500;color:var(--muted-foreground)}
.box{display:grid;gap:8px;padding:12px 16px}
table{width:100%;border-collapse:collapse}
.tw{overflow-x:auto}
th{font-size:12px;font-weight:500;color:var(--muted-foreground);text-align:left;word-break:keep-all}
th,td{padding:6px 8px;border-bottom:1px solid var(--border);vertical-align:top;overflow-wrap:break-word}
.w,.mono,pre{overflow-wrap:anywhere}
td.w{min-width:6em}
.nw{white-space:nowrap}
.mono,pre{font-family:var(--font-mono);font-size:12px}
pre{margin:0;padding:16px;border-radius:var(--radius);background:var(--code-background);white-space:pre-wrap}
ul{margin:0;padding-left:18px}
dl{display:grid;grid-template-columns:max-content minmax(0,1fr);gap:4px 12px;margin:0}
dt{color:var(--muted-foreground)}
dd{margin:0;min-width:0}
img{display:block;max-width:100%;height:auto;border-radius:var(--radius)}
.b{display:inline-block;max-width:100%;padding:0 8px;border:1px solid currentColor;border-radius:var(--radius);font-size:12px;white-space:normal}
td.nw .b{white-space:nowrap;border-radius:999px}
.t-success{color:var(--success)}.t-warning{color:var(--warning)}.t-destructive{color:var(--destructive)}
.t-info{color:var(--info)}.t-muted{color:var(--muted-foreground)}
.sub{margin-top:4px;font-size:12px}
.tc>li+li{margin-top:4px}
.note{border-left:3px solid var(--primary);padding:4px 12px}
@media (max-width:640px){
table,tbody,tr,td{display:block}
thead{display:none}
tr{padding:6px 0;border-bottom:1px solid var(--border)}
td,td.nw,td.w{padding:2px 0;border:0;white-space:normal;min-width:0}
td.nw .b{white-space:normal;border-radius:var(--radius)}
td[data-label]::before{content:attr(data-label);display:block;font:12px var(--font-sans);color:var(--muted-foreground)}
dl{grid-template-columns:minmax(0,1fr);gap:0}
dd{margin-bottom:6px}
}
"""

class CardError(ValueError):
    pass

class CardArgParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        self.print_usage(sys.stderr); sys.stderr.write(f"error: {message}\n"); sys.exit(64)

def esc(v: object) -> str:
    return html.escape(str(v), quote=True)

def plain(v: object) -> str:
    if isinstance(v, dict):
        v = v.get("text")
    if isinstance(v, list):
        return "\n".join(plain(i) for i in v)
    return "" if v is None else str(v)

def cell(v: object) -> str:
    if v is None or v == "" or v == []:
        return '<span class="t-muted">—</span>'
    if isinstance(v, list):
        return "<ul>" + "".join(f"<li>{cell(i)}</li>" for i in v) + "</ul>"
    if isinstance(v, dict):
        tone = v.get("tone")
        if tone is not None and tone not in TONES:
            raise CardError(f"unknown tone {tone!r}; expected one of {', '.join(TONES)}")
        return f'<span class="b t-{tone}">{esc(plain(v))}</span>' if tone else esc(plain(v))
    return esc(v)

def rows_of(data: dict, key: str) -> list[dict]:
    rows = data.get(key) or []
    if not isinstance(rows, list) or not all(isinstance(r, dict) for r in rows):
        raise CardError(f"`{key}` must be a list of objects")
    return rows

def obj_of(data: dict, key: str) -> dict:
    val = data.get(key) or {}
    if not isinstance(val, dict):
        raise CardError(f"`{key}` must be an object")
    return val

def tiles(pairs) -> str:
    body = "".join(f'<div class="tile"><b>{esc(k)}</b>{cell(v)}</div>' for k, v in pairs)
    return f'<div class="tiles">{body}</div>' if body else ""

def ticket_cell(obj: dict, lab) -> str | None:
    has_one, has_many = obj.get("ticket") not in (None, "", []), "tickets" in obj and obj["tickets"] is not None
    if has_one and has_many:
        raise CardError("specify either `ticket` or `tickets`, not both")
    if has_many:
        ts = obj["tickets"]
        if not isinstance(ts, list) or len(ts) != 2:
            raise CardError("`tickets` must be a list of exactly 2 distinct Tickets")
        norms = [plain(t).strip().lower() for t in ts]
        if any(not n for n in norms) or len(set(norms)) != 2:
            raise CardError("`tickets` must contain 2 distinct non-empty Tickets")
        joined = " + ".join(cell(t) for t in ts)
        return f'<span class="b t-info">{esc(lab("co_dispatch"))}</span> {joined}'
    return cell(obj.get("ticket")) if has_one else None

def ticket_changes_cell(val: object) -> str:
    entries: list[tuple[object, object]] = []
    if isinstance(val, dict):
        if not val or not all(isinstance(k, str) and k.strip() for k in val):
            raise CardError("`ticket_changes` keys must be non-empty strings")
        entries = list(val.items())
    elif isinstance(val, list):
        if not val or not all(isinstance(x, dict) and x.get("ticket") not in (None, "") for x in val):
            raise CardError("`ticket_changes` list items must be objects with non-empty `ticket`")
        entries = [(x["ticket"], x.get("changes")) for x in val]
    else:
        raise CardError("`ticket_changes` must be a non-empty list or object")
    items = [f'<li><span class="b t-info">{esc(plain(t))}</span> {cell(ch)}</li>' for t, ch in entries]
    return f'<ul class="tc">{"".join(items)}</ul>'

def table(rows: list[dict], cols: tuple[str, ...], lab, detail: str | None = None) -> str:
    if not rows:
        return ""
    if "severity" in cols:
        rows = sorted(rows, key=lambda r: SEVERITY_RANK.get(plain(r.get("severity")).strip().lower(), 9))
    out = []
    for r in rows:
        def _td(c: str) -> str:
            val = (ticket_cell(r, lab) or cell(None)) if c == "ticket" else cell(r.get(c))
            if c == "change" and r.get("overlap") not in (None, "", []):
                val += f'<div class="sub"><div class="t-muted">{esc(lab("overlap"))}</div><div class="mono">{cell(r["overlap"])}</div></div>'
            return f'<td class="{CELL_CLASS.get(c, "")}" data-label="{esc(lab(c))}">{val}</td>'
        tds = "".join(_td(c) for c in cols)
        out.append(f"<tr>{tds}</tr>")
        if detail and r.get(detail) not in (None, ""):
            out.append(f'<tr><td colspan="{len(cols)}"><pre>{esc(plain(r[detail]))}</pre></td></tr>')
    head = "".join(f'<th class="{CELL_CLASS.get(c, "")}">{esc(lab(c))}</th>' for c in cols)
    return f'<div class="tw"><table><thead><tr>{head}</tr></thead><tbody>{"".join(out)}</tbody></table></div>'

def box(it: dict, head: tuple[str, ...], keys: tuple[str, ...], lab) -> str:
    h_parts = []
    for k in head:
        if k == "ticket":
            tk = ticket_cell(it, lab)
            if tk is not None:
                h_parts.append(tk)
        elif it.get(k) not in (None, ""):
            h_parts.append(cell(it[k]))
    title = " · ".join(h_parts)
    img = f'<img src="{esc(plain(it["image"]))}" alt="{esc(plain(it.get("title", "")))}">' if it.get("image") else ""
    mono_attr = ' class="mono"'
    kv = "".join(
        f"<dt>{esc(lab(k))}</dt><dd{mono_attr if k == 'overlap' else ''}>"
        f"{ticket_changes_cell(it[k]) if k == 'ticket_changes' else cell(it[k])}</dd>"
        for k in keys if k in it
    )
    return f'<section class="box"><h3>{title}</h3>{img}' + (f"<dl>{kv}</dl>" if kv else "") + "</section>"

def render(data: object) -> str:
    if not isinstance(data, dict):
        raise CardError("top-level JSON must be an object")
    kind, lang = data.get("kind"), data.get("lang", "en")
    if not isinstance(kind, str) or kind not in KINDS:
        raise CardError(f"unknown kind {kind!r}; expected one of {', '.join(KINDS)}")
    if not isinstance(lang, str) or lang not in LABELS:
        raise CardError(f"unknown lang {lang!r}; expected one of {', '.join(LABELS)}")
    labels = {**LABELS[lang], **obj_of(data, "labels")}
    lab = lambda k: labels.get(k, k)
    parts = [tiles(obj_of(data, "summary").items())]
    for block in KINDS[kind]:
        if block[0] == "fields":
            parts.append(tiles((lab(k), data[k]) for k in block[1] if k in data))
        elif block[0] == "table":
            body = table(rows_of(data, block[1]), block[3], lab)
            parts += [f"<h3>{esc(lab(block[2]))}</h3>" if block[2] and body else "", body]
        elif block[0] == "boxes":
            parts += [box(it, block[2], block[3], lab) for it in rows_of(data, block[1])]
        else:
            groups: dict[tuple[str, str], list[dict]] = {}
            for r in rows_of(data, block[1]):
                groups.setdefault((plain(r.get("tier", "")), plain(r.get("category", ""))), []).append(r)
            for (tier, cat), rs in sorted(groups.items(), key=lambda g: TIER_RANK.get(g[0][0].strip().lower(), 9)):
                parts += [f"<h3>{esc(tier)} · {esc(cat)} · {len(rs)}</h3>", table(rs, block[2], lab, detail="excerpt")]
    if data.get("notes"):
        parts.append(f'<div class="note">{cell(data["notes"])}</div>')
    return (
        f'<!doctype html>\n<html lang="{esc(lang)}"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        f"<title>{esc(plain(data.get('title', kind)))}</title><style>{CSS}</style></head>"
        f'<body><div class="card">{"".join(p for p in parts if p)}</div></body></html>\n'
    )

def main() -> None:
    ap = CardArgParser(prog="render-card.py", usage="render-card.py [--out PATH] [file]", allow_abbrev=False)
    ap.add_argument("file", nargs="?")
    ap.add_argument("--out")
    ns = ap.parse_args()
    try:
        raw = sys.stdin.buffer.read() if ns.file in (None, "-") else pathlib.Path(ns.file).read_bytes()
    except OSError as exc:
        sys.exit(f"render-card.py: cannot read input: {exc.strerror}")
    try:
        data = json.loads(raw.decode("utf-8"))
        doc = render(data)
    except (UnicodeDecodeError, json.JSONDecodeError, CardError) as exc:
        sys.stderr.write(f"render-card.py: {exc}\n"); sys.exit(65)
    try:
        if ns.out:
            out = pathlib.Path(ns.out).resolve()
            out.write_text(doc, encoding="utf-8")
        else:
            tmp_dir = pathlib.Path(tempfile.gettempdir()).resolve()
            # TMPDIR may point into a checkout, and a card left there would show up as a repository change.
            if any((d / ".git").exists() for d in (tmp_dir, *tmp_dir.parents)):
                sys.exit(f"render-card.py: temp dir {tmp_dir} is inside a Git worktree; set TMPDIR elsewhere or pass --out")
            fd, tmp = tempfile.mkstemp(prefix=f"babbage-{data['kind']}-", suffix=".html", dir=tmp_dir)
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write(doc)
            out = pathlib.Path(tmp).resolve()
    except OSError as exc:
        sys.exit(f"render-card.py: cannot write output: {exc.strerror}")
    print(out)

if __name__ == "__main__":
    main()
