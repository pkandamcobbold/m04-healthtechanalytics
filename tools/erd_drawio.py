#!/usr/bin/env python3
"""
erd_drawio.py — the shared ERD generator behind both diagrams.

    tools/make_erd.py         -> 02_reporting_layer/erd/target_design.drawio
    tools/make_source_erd.py  -> 02_reporting_layer/erd/source_schema.drawio

WHY A GENERATOR
---------------
Hand-placing a dozen tables and twenty-odd relationships gives you diagonal
lines that cut across tables. This computes the geometry instead, using a
strict CHANNEL LAYOUT so the result is readable by construction:

    [ left channel ]  [ COLUMN A ]  [ middle channel ]  [ COLUMN B ]  [ right ch ]
       A -> A                          A -> B                           B -> B

  * The two table columns are the only places a table is ever placed. Nothing
    sits in a channel, so a connector routed down a channel can never cross a
    table.
  * Every connector is orthogonal (exit sideways, run along its own vertical
    lane, enter sideways). No diagonals, no wandering.
  * Each connector gets its OWN lane x-position, so lines never sit on top of
    one another. Lanes are ordered to minimise crossings, and where lines must
    cross, draw.io draws a little arc hop (jumpStyle=arc).
  * Connectors attach to the exact referencing column row and the exact primary
    key row, not to the edge of the box.

CARDINALITY is passed in per relationship rather than guessed, because the two
ends are decided by different things:
  * parent end -- how many parent rows one child row points at. Decided by the
    DDL: a NOT NULL foreign key means EXACTLY one (ERmandOne, double bar); a
    nullable one, or no foreign key at all, means ZERO-or-one (ERzeroToOne).
  * child end -- how many child rows one parent row has. NOTHING in a schema
    forces a parent to have children, so it is always ZERO-or-many
    (ERzeroToMany, circle + crow's foot) -- never a plain crow's foot, which
    would claim "at least one".
"""

import pathlib
from xml.sax.saxutils import escape

# ---------------------------------------------------------------- geometry ---
TW = 320          # table width
GUT = 44          # key-marker gutter column width
RH = 26           # height of one column row
HDR1 = 30         # header height, name only
HDR2 = 44         # header height, name + subtitle

ROW_STYLE = ("shape=tableRow;horizontal=0;startSize=0;swimlaneHead=0;swimlaneBody=0;"
             "fillColor=none;collapsible=0;dropTarget=0;points=[[0,0.5],[1,0.5]];"
             "portConstraint=eastwest;top=0;left=0;right=0;bottom=0;")
KEY_STYLE = ("shape=partialRectangle;connectable=0;fillColor=none;top=0;left=0;bottom=0;"
             "right=0;fontStyle=1;fontSize=11;overflow=hidden;whiteSpace=wrap;html=1;")
NAME_STYLE = ("shape=partialRectangle;connectable=0;fillColor=none;top=0;left=0;bottom=0;"
              "right=0;align=left;spacingLeft=6;fontSize=11;overflow=hidden;"
              "whiteSpace=wrap;html=1;")


def build(out, agent, diagram_id, diagram_name, title, subtitle,
          tables, col_a, col_b, head_a, head_b, rels, legend, legend_note,
          left_x, right_x, left_lanes, mid_lane_0, mid_lane_step, right_lanes,
          page_w, page_h, top=150, gap=70, emphasise=None,
          legend_h=212, note_h=80, italic_keys=("FK", "ref")):
    """Write one .drawio file. See make_erd.py / make_source_erd.py for the data."""

    def header(tid):
        return HDR2 if tables[tid][1] else HDR1

    def height(tid):
        return header(tid) + RH * len(tables[tid][3])

    pos = {}
    for column, cx in ((col_a, left_x), (col_b, right_x)):
        y = top
        for tid in column:
            pos[tid] = (cx, y)
            y += height(tid) + gap

    def row_y(tid, idx):
        """Vertical centre of column row `idx` (1-based) of table `tid`."""
        return pos[tid][1] + header(tid) + (idx - 1) * RH + RH // 2

    # assign lanes ------------------------------------------------------------
    # middle: order by destination (top table in column B gets the leftmost
    # lane), so the bundle fans out tidily instead of criss-crossing.
    lane = {}
    mid = [r for r in rels if r[5] == "mid"]
    mid.sort(key=lambda r: (col_b.index(r[2]), row_y(r[0], r[1])))
    for i, r in enumerate(mid):
        lane[id(r)] = mid_lane_0 + i * mid_lane_step
    # left: the lowest source takes the outermost lane, so these never cross.
    left = [r for r in rels if r[5] == "left"]
    left.sort(key=lambda r: -row_y(r[0], r[1]))
    for i, r in enumerate(left):
        lane[id(r)] = left_lanes[i]
    right = [r for r in rels if r[5] == "right"]
    right.sort(key=lambda r: col_b.index(r[2]))
    for i, r in enumerate(right):
        lane[id(r)] = right_lanes[i]

    # ------------------------------------------------------------- build ---
    x = []
    a = x.append
    a(f'<mxfile host="app.diagrams.net" agent="{agent}" type="device">')
    a(f'  <diagram id="{diagram_id}" name="{escape(diagram_name)}">')
    a('    <mxGraphModel dx="1600" dy="900" grid="0" gridSize="10" guides="1" tooltips="1" '
      f'connect="1" arrows="1" fold="1" page="1" pageScale="1" pageWidth="{page_w}" '
      f'pageHeight="{page_h}" math="0" shadow="0">')
    a('      <root>')
    a('        <mxCell id="0" />')
    a('        <mxCell id="1" parent="0" />')

    a(f'        <mxCell id="title" value="{escape(title)}" '
      'style="text;html=1;fontSize=24;fontStyle=1;align=left;verticalAlign=middle;" '
      'vertex="1" parent="1"><mxGeometry x="80" y="40" width="800" height="40" as="geometry" /></mxCell>')
    a(f'        <mxCell id="sub" value="{escape(subtitle)}" '
      'style="text;html=1;fontSize=12;fontColor=#555555;align=left;verticalAlign=middle;" '
      'vertex="1" parent="1"><mxGeometry x="80" y="74" width="1100" height="24" as="geometry" /></mxCell>')
    for cid, (text, colour), cx in (("hFact", head_a, left_x), ("hDim", head_b, right_x)):
        a(f'        <mxCell id="{cid}" value="{escape(text)}" style="text;html=1;fontSize=12;fontStyle=1;'
          f'fontColor={colour};align=left;" vertex="1" parent="1">'
          f'<mxGeometry x="{cx}" y="{top-32}" width="200" height="20" as="geometry" /></mxCell>')

    for tid, (ttl, sub, (fill, stroke), cols) in tables.items():
        px, py = pos[tid]
        hdr = header(tid)
        label = escape(ttl) + (f"&#xa;{escape(sub)}" if sub else "")
        sw = ";strokeWidth=2" if tid == emphasise else ""
        a(f'        <mxCell id="{tid}" value="{label}" style="shape=table;startSize={hdr};'
          'container=1;collapsible=1;childLayout=tableLayout;fixedRows=1;rowLines=0;fontStyle=1;'
          'align=center;resizeLast=1;html=1;'
          f'fillColor={fill};strokeColor={stroke}{sw};" vertex="1" parent="1">'
          f'<mxGeometry x="{px}" y="{py}" width="{TW}" height="{height(tid)}" as="geometry" /></mxCell>')
        for i, (key, name) in enumerate(cols, start=1):
            ry = hdr + (i - 1) * RH
            rid = f"{tid}R{i}"
            a(f'        <mxCell id="{rid}" style="{ROW_STYLE}" vertex="1" parent="{tid}">'
              f'<mxGeometry y="{ry}" width="{TW}" height="{RH}" as="geometry" /></mxCell>')
            ks = KEY_STYLE.replace("fontStyle=1", "fontStyle=2") if key in italic_keys else KEY_STYLE
            a(f'        <mxCell id="{rid}k" value="{escape(key)}" style="{ks}" vertex="1" parent="{rid}">'
              f'<mxGeometry width="{GUT}" height="{RH}" as="geometry" /></mxCell>')
            a(f'        <mxCell id="{rid}n" value="{escape(name)}" style="{NAME_STYLE}" '
              f'vertex="1" parent="{rid}">'
              f'<mxGeometry x="{GUT}" width="{TW-GUT}" height="{RH}" as="geometry" /></mxCell>')

    for n, (st, sr, dt, dr, lbl, chan, parent_end, dashed) in enumerate(rels, start=1):
        ln = lane[id(rels[n - 1])]
        sy, dy = row_y(st, sr), row_y(dt, dr)
        ex, en = {"mid": (1, 0), "left": (0, 0), "right": (1, 1)}[chan]
        dash = "dashed=1;" if dashed else ""
        style = (f'edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;fontSize=11;{dash}'
                 f'exitX={ex};exitY=0.5;exitDx=0;exitDy=0;entryX={en};entryY=0.5;entryDx=0;entryDy=0;'
                 f'startArrow=ERzeroToMany;startFill=0;endArrow={parent_end};endFill=0;'
                 'strokeColor=#6E6E6E;jumpStyle=arc;jumpSize=10;')
        a(f'        <mxCell id="r{n}" value="{escape(lbl)}" style="{style}" edge="1" parent="1" '
          f'source="{st}R{sr}" target="{dt}R{dr}">')
        a('          <mxGeometry relative="1" as="geometry"><Array as="points">'
          f'<mxPoint x="{ln}" y="{sy}" /><mxPoint x="{ln}" y="{dy}" />'
          '</Array></mxGeometry>')
        a('        </mxCell>')

    # legend, parked below column A where no lane runs
    ly = max(pos[t][1] + height(t) for t in col_a) + 60
    a(f'        <mxCell id="lg" value="Legend" style="rounded=0;whiteSpace=wrap;html=1;'
      'verticalAlign=top;align=left;spacingLeft=8;spacingTop=4;fontStyle=1;fillColor=#f9f9f9;'
      f'strokeColor=#b3b3b3;" vertex="1" parent="1"><mxGeometry x="{left_x}" y="{ly}" '
      f'width="700" height="{legend_h}" as="geometry" /></mxCell>')
    for i, ((fill, stroke), text) in enumerate(legend):
        yy = ly + 32 + i * 22
        a(f'        <mxCell id="lgb{i}" value="" style="rounded=0;whiteSpace=wrap;html=1;'
          f'fillColor={fill};strokeColor={stroke};" vertex="1" parent="1">'
          f'<mxGeometry x="{left_x+16}" y="{yy}" width="20" height="14" as="geometry" /></mxCell>')
        a(f'        <mxCell id="lgt{i}" value="{escape(text)}" style="text;html=1;align=left;'
          f'fontSize=11;" vertex="1" parent="1"><mxGeometry x="{left_x+46}" y="{yy-3}" '
          'width="620" height="20" as="geometry" /></mxCell>')
    a(f'        <mxCell id="lgn" value="{legend_note}" '
      'style="text;html=1;align=left;verticalAlign=top;fontSize=10;fontColor=#555555;" '
      f'vertex="1" parent="1"><mxGeometry x="{left_x+16}" y="{ly+122}" width="680" '
      f'height="{note_h}" as="geometry" /></mxCell>')

    a('      </root>')
    a('    </mxGraphModel>')
    a('  </diagram>')
    a('</mxfile>')

    out = pathlib.Path(out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("\n".join(x) + "\n", encoding="utf-8")
    print(f"wrote {out}")
    print(f"  tables {len(tables)}  rows {sum(len(v[3]) for v in tables.values())}  "
          f"relationships {len(rels)}")

    svg = out.with_suffix(".svg")
    svg.write_text(
        _svg(tables, pos, header, height, rels, lane, row_y, col_a,
             title, subtitle, head_a, head_b, left_x, right_x, top,
             legend, legend_note, emphasise),
        encoding="utf-8")
    print(f"wrote {svg}")


# ------------------------------------------------------------------- SVG ----
# A standalone picture of the same model, rendered from the same geometry, so
# the repository carries a viewable diagram without needing draw.io installed.
# SVG rather than PNG on purpose: it is text (so it diffs in git), it stays
# sharp at any zoom, and GitHub renders it inline.

def _t(s):
    return (str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))


def _marker(x, y, d, kind):
    """Crow's-foot notation at a box edge (x, y), pointing outward by d (+1/-1)."""
    g = []
    if kind == "ERzeroToMany":            # circle + crow's foot = ZERO or many
        g.append(f'<path d="M{x + d * 11},{y} L{x},{y - 6} M{x + d * 11},{y} L{x},{y} '
                 f'M{x + d * 11},{y} L{x},{y + 6}" fill="none" stroke="#333" stroke-width="1.3"/>')
        g.append(f'<circle cx="{x + d * 16}" cy="{y}" r="4.2" fill="#fff" stroke="#333" stroke-width="1.3"/>')
    elif kind == "ERmandOne":             # double bar = EXACTLY one
        for off in (6, 11):
            g.append(f'<line x1="{x + d * off}" y1="{y - 6}" x2="{x + d * off}" y2="{y + 6}" '
                     f'stroke="#333" stroke-width="1.6"/>')
    else:                                 # ERzeroToOne: bar + circle = ZERO or one
        g.append(f'<line x1="{x + d * 5}" y1="{y - 6}" x2="{x + d * 5}" y2="{y + 6}" '
                 f'stroke="#333" stroke-width="1.6"/>')
        g.append(f'<circle cx="{x + d * 12}" cy="{y}" r="4.2" fill="#fff" stroke="#333" stroke-width="1.3"/>')
    return "".join(g)


def _svg(tables, pos, header, height, rels, lane, row_y, col_a,
         title, subtitle, head_a, head_b, left_x, right_x, top,
         legend, legend_note, emphasise):
    o = []
    # edges first, so tables paint over the stubs that meet them
    for r in rels:
        st, sr, dt, dr, lbl, chan, parent_end, dashed = r
        ln = lane[id(r)]
        sy, dy = row_y(st, sr), row_y(dt, dr)
        sx = pos[st][0] + (TW if chan in ("mid", "right") else 0)
        dx = pos[dt][0] + (TW if chan == "right" else 0)
        sd = 1 if chan in ("mid", "right") else -1
        dd = 1 if chan == "right" else -1
        da = ' stroke-dasharray="6 4"' if dashed else ""
        o.append(f'<polyline points="{sx},{sy} {ln},{sy} {ln},{dy} {dx},{dy}" fill="none" '
                 f'stroke="#6E6E6E" stroke-width="1.3"{da}/>')
        o.append(_marker(sx, sy, sd, "ERzeroToMany"))
        o.append(_marker(dx, dy, dd, parent_end))
        if lbl:
            # Anchor each label to its OWN source row, never to the midpoint of the
            # line: two lines sharing a midpoint would print on top of each other.
            # Left-channel labels run leftwards so they cannot reach the table column.
            lx, anchor = ((ln - 6, "end") if chan == "left" else (ln + 6, "start"))
            o.append(f'<text x="{lx}" y="{sy - 5}" font-size="10" fill="#444" '
                     f'text-anchor="{anchor}" '
                     f'font-family="Helvetica,Arial,sans-serif">{_t(lbl)}</text>')

    for tid, (ttl, sub, (fill, stroke), cols) in tables.items():
        px, py = pos[tid]
        hdr, h = header(tid), height(tid)
        sw = 2.2 if tid == emphasise else 1.2
        o.append(f'<rect x="{px}" y="{py}" width="{TW}" height="{h}" rx="3" fill="{fill}" '
                 f'stroke="{stroke}" stroke-width="{sw}"/>')
        o.append(f'<line x1="{px}" y1="{py + hdr}" x2="{px + TW}" y2="{py + hdr}" '
                 f'stroke="{stroke}" stroke-width="1.2"/>')
        o.append(f'<line x1="{px + GUT}" y1="{py + hdr}" x2="{px + GUT}" y2="{py + h}" '
                 f'stroke="{stroke}" stroke-width="0.7" opacity="0.55"/>')
        o.append(f'<text x="{px + TW / 2}" y="{py + (19 if sub else 20)}" font-size="13" '
                 f'font-weight="bold" text-anchor="middle" '
                 f'font-family="Helvetica,Arial,sans-serif">{_t(ttl)}</text>')
        if sub:
            o.append(f'<text x="{px + TW / 2}" y="{py + 35}" font-size="10" fill="#555" '
                     f'text-anchor="middle" font-family="Helvetica,Arial,sans-serif">{_t(sub)}</text>')
        for i, (key, name) in enumerate(cols):
            ty = py + hdr + i * RH + 17
            if key:
                o.append(f'<text x="{px + 8}" y="{ty}" font-size="10" font-weight="bold" '
                         f'fill="#333" font-family="Helvetica,Arial,sans-serif">{_t(key)}</text>')
            o.append(f'<text x="{px + GUT + 6}" y="{ty}" font-size="11" '
                     f'font-family="Helvetica,Arial,sans-serif">{_t(name)}</text>')

    o.append(f'<text x="80" y="54" font-size="23" font-weight="bold" '
             f'font-family="Helvetica,Arial,sans-serif">{_t(title)}</text>')
    o.append(f'<text x="80" y="84" font-size="12" fill="#555" '
             f'font-family="Helvetica,Arial,sans-serif">{_t(subtitle)}</text>')
    for (txt, colour), cx in ((head_a, left_x), (head_b, right_x)):
        o.append(f'<text x="{cx}" y="{top - 16}" font-size="12" font-weight="bold" fill="{colour}" '
                 f'font-family="Helvetica,Arial,sans-serif">{_t(txt)}</text>')

    ly = max(pos[t][1] + height(t) for t in col_a) + 60
    lines = legend_note.replace("&#xa;", "\n").replace("&#8226;", "•") \
        .replace("&#8212;", "—").replace("&#39;", "'") \
        .replace("&#8220;", "“").replace("&#8221;", "”").split("\n")
    lh = 44 + len(legend) * 22 + len(lines) * 14
    o.append(f'<rect x="{left_x}" y="{ly}" width="760" height="{lh}" rx="3" fill="#f9f9f9" '
             f'stroke="#b3b3b3" stroke-width="1"/>')
    o.append(f'<text x="{left_x + 10}" y="{ly + 20}" font-size="12" font-weight="bold" '
             f'font-family="Helvetica,Arial,sans-serif">Legend</text>')
    for i, ((fill, stroke), text) in enumerate(legend):
        yy = ly + 34 + i * 22
        o.append(f'<rect x="{left_x + 16}" y="{yy}" width="20" height="14" fill="{fill}" '
                 f'stroke="{stroke}"/>')
        o.append(f'<text x="{left_x + 46}" y="{yy + 11}" font-size="11" '
                 f'font-family="Helvetica,Arial,sans-serif">{_t(text)}</text>')
    for i, line in enumerate(lines):
        o.append(f'<text x="{left_x + 16}" y="{ly + 44 + len(legend) * 22 + i * 14}" font-size="10" '
                 f'fill="#555" font-family="Helvetica,Arial,sans-serif">{_t(line)}</text>')

    # Left-channel labels are right-aligned, so they run off the left edge unless the
    # whole drawing is shifted. Work out the worst overhang and pad by it.
    # (~5.2 px per character at font-size 10.)
    overhang = min([lane[id(r)] - 6 - len(r[4]) * 5.2
                    for r in rels if r[5] == "left" and r[4]] + [0])
    pad = int(max(0, 12 - overhang))
    # leave room to the right of the outermost lane for its edge label
    w = pad + max(max(pos[t][0] for t in pos) + TW + 60, left_x + 820,
                  max(lane.values()) + 300)
    hgt = max(max(pos[t][1] + height(t) for t in pos), ly + lh) + 50
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{hgt}" '
            f'viewBox="0 0 {w} {hgt}">\n<rect width="100%" height="100%" fill="#ffffff"/>\n'
            f'<g transform="translate({pad},0)">\n'
            + "\n".join(o) + "\n</g>\n</svg>\n")
