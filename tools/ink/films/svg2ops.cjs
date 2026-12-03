// One filmed SVG frame -> a flat display list the app draws with CoreGraphics (19 Nov port).
// The modules emit plain SVG: <svg> <g transform clip-path> <path> <rect> <circle> <defs><clipPath>. Every
// coordinate is put through its transforms here, arcs become cubics, so the app only knows four commands.
//   ops: [{t:0 fill nonzero | 1 fill even-odd | 2 stroke, w: stroke width (grid units), c: clip index or -1, p: [cmds]}]
//   clips: [[cmds]]   cmds: 0 x y = move, 1 x y = line, 2 x1 y1 x2 y2 x y = cubic, 3 = close
'use strict';
const K = 0.5522847498307936;

function attrs(s) { const o = {}; for (const m of s.matchAll(/([\w:-]+)\s*=\s*"([^"]*)"/g)) o[m[1]] = m[2]; return o; }
const mul = (a, b) => [a[0]*b[0]+a[2]*b[1], a[1]*b[0]+a[3]*b[1], a[0]*b[2]+a[2]*b[3], a[1]*b[2]+a[3]*b[3], a[0]*b[4]+a[2]*b[5]+a[4], a[1]*b[4]+a[3]*b[5]+a[5]];
const I = [1, 0, 0, 1, 0, 0];
function parseTransform(s) {
  let m = I;
  if (!s) return m;
  for (const t of s.matchAll(/(\w+)\s*\(([^)]*)\)/g)) {
    const v = t[2].trim().split(/[\s,]+/).filter(Boolean).map(Number);
    let n;
    switch (t[1]) {
      case 'translate': n = [1, 0, 0, 1, v[0], v[1] || 0]; break;
      case 'scale': n = [v[0], 0, 0, v.length > 1 ? v[1] : v[0], 0, 0]; break;
      case 'rotate': { const a = v[0] * Math.PI / 180, c = Math.cos(a), s2 = Math.sin(a); n = [c, s2, -s2, c, 0, 0];
        if (v.length > 2) n = mul(mul([1, 0, 0, 1, v[1], v[2]], n), [1, 0, 0, 1, -v[1], -v[2]]); break; }
      case 'matrix': n = v; break;
      default: throw new Error('transform ' + t[1]);
    }
    m = mul(m, n);
  }
  return m;
}

// path data -> absolute segments [['M',x,y],['L',x,y],['C',...6],['Z']]
function parseD(d) {
  const toks = d.match(/[a-zA-Z]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?/g) || [];
  const out = []; let i = 0, cmd = null, x = 0, y = 0, sx = 0, sy = 0, lc = null, lq = null;
  const num = () => +toks[i++];
  const flag = () => { // arc flags may be packed ("011")
    const t = toks[i];
    if (t.length > 1 && /^[01]/.test(t)) { toks[i] = t.slice(1); return +t[0]; }
    i++; return +t;
  };
  while (i < toks.length) {
    if (/[a-zA-Z]/.test(toks[i])) cmd = toks[i++];
    const rel = cmd === cmd.toLowerCase(), C = cmd.toUpperCase();
    const ox = rel ? x : 0, oy = rel ? y : 0;
    if (C === 'M') { x = ox + num(); y = oy + num(); sx = x; sy = y; out.push(['M', x, y]); cmd = rel ? 'l' : 'L'; lc = lq = null; }
    else if (C === 'L') { x = ox + num(); y = oy + num(); out.push(['L', x, y]); lc = lq = null; }
    else if (C === 'H') { x = (rel ? x : 0) + num(); out.push(['L', x, y]); lc = lq = null; }
    else if (C === 'V') { y = (rel ? y : 0) + num(); out.push(['L', x, y]); lc = lq = null; }
    else if (C === 'C') { const a = [ox + num(), oy + num(), ox + num(), oy + num(), ox + num(), oy + num()]; out.push(['C', ...a]); lc = [a[2], a[3]]; x = a[4]; y = a[5]; lq = null; }
    else if (C === 'S') { const c1 = lc ? [2 * x - lc[0], 2 * y - lc[1]] : [x, y]; const a = [ox + num(), oy + num(), ox + num(), oy + num()]; out.push(['C', c1[0], c1[1], ...a]); lc = [a[0], a[1]]; x = a[2]; y = a[3]; lq = null; }
    else if (C === 'Q' || C === 'T') {
      const q = C === 'Q' ? [ox + num(), oy + num()] : (lq ? [2 * x - lq[0], 2 * y - lq[1]] : [x, y]);
      const e = [ox + num(), oy + num()];
      out.push(['C', x + 2 / 3 * (q[0] - x), y + 2 / 3 * (q[1] - y), e[0] + 2 / 3 * (q[0] - e[0]), e[1] + 2 / 3 * (q[1] - e[1]), e[0], e[1]]);
      lq = q; lc = null; x = e[0]; y = e[1];
    }
    else if (C === 'A') { const rx = num(), ry = num(), rot = num(), la = flag(), sw = flag(), ex = ox + num(), ey = oy + num();
      for (const c of arcToCubics(x, y, rx, ry, rot, la, sw, ex, ey)) out.push(['C', ...c]); x = ex; y = ey; lc = lq = null; }
    else if (C === 'Z') { out.push(['Z']); x = sx; y = sy; lc = lq = null; }
    else throw new Error('path command ' + cmd);
  }
  return out;
}

function arcToCubics(x1, y1, rx, ry, phi, fa, fs, x2, y2) {
  if (x1 === x2 && y1 === y2) return [];
  rx = Math.abs(rx); ry = Math.abs(ry);
  if (!rx || !ry) return [[x1, y1, x2, y2, x2, y2]];
  const p = phi * Math.PI / 180, cp = Math.cos(p), sp = Math.sin(p);
  const dx = (x1 - x2) / 2, dy = (y1 - y2) / 2, x1p = cp * dx + sp * dy, y1p = -sp * dx + cp * dy;
  let l = x1p * x1p / (rx * rx) + y1p * y1p / (ry * ry);
  if (l > 1) { l = Math.sqrt(l); rx *= l; ry *= l; }
  const s = (fa === fs ? -1 : 1) * Math.sqrt(Math.max(0, (rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p) / (rx * rx * y1p * y1p + ry * ry * x1p * x1p)));
  const cxp = s * rx * y1p / ry, cyp = -s * ry * x1p / rx;
  const cx = cp * cxp - sp * cyp + (x1 + x2) / 2, cy = sp * cxp + cp * cyp + (y1 + y2) / 2;
  const ang = (ux, uy, vx, vy) => { const a = Math.atan2(ux * vy - uy * vx, ux * vx + uy * vy); return a; };
  const t1 = ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry);
  let dt = ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry);
  if (!fs && dt > 0) dt -= 2 * Math.PI; else if (fs && dt < 0) dt += 2 * Math.PI;
  const n = Math.max(1, Math.ceil(Math.abs(dt) / (Math.PI / 2) - 1e-9)), d = dt / n, out = [];
  const pt = (t) => [cx + rx * Math.cos(t) * cp - ry * Math.sin(t) * sp, cy + rx * Math.cos(t) * sp + ry * Math.sin(t) * cp];
  const dv = (t) => [-rx * Math.sin(t) * cp - ry * Math.cos(t) * sp, -rx * Math.sin(t) * sp + ry * Math.cos(t) * cp];
  const k = 4 / 3 * Math.tan(d / 4);
  for (let j = 0; j < n; j++) {
    const a = t1 + j * d, b = a + d, P0 = pt(a), P3 = pt(b), D0 = dv(a), D3 = dv(b);
    out.push([P0[0] + k * D0[0], P0[1] + k * D0[1], P3[0] - k * D3[0], P3[1] - k * D3[1], j === n - 1 ? x2 : P3[0], j === n - 1 ? y2 : P3[1]]);
  }
  return out;
}

function rectD(a) {
  const x = +a.x || 0, y = +a.y || 0, w = +a.width, h = +a.height;
  let rx = a.rx !== undefined ? +a.rx : (a.ry !== undefined ? +a.ry : 0), ry = a.ry !== undefined ? +a.ry : rx;
  rx = Math.min(rx, w / 2); ry = Math.min(ry, h / 2);
  if (!(w > 0 && h > 0)) return [];
  if (!rx || !ry) return [['M', x, y], ['L', x + w, y], ['L', x + w, y + h], ['L', x, y + h], ['Z']];
  const kx = rx * K, ky = ry * K;
  return [['M', x + rx, y], ['L', x + w - rx, y], ['C', x + w - rx + kx, y, x + w, y + ry - ky, x + w, y + ry], ['L', x + w, y + h - ry],
    ['C', x + w, y + h - ry + ky, x + w - rx + kx, y + h, x + w - rx, y + h], ['L', x + rx, y + h], ['C', x + rx - kx, y + h, x, y + h - ry + ky, x, y + h - ry],
    ['L', x, y + ry], ['C', x, y + ry - ky, x + rx - kx, y, x + rx, y], ['Z']];
}
function circleD(a) {
  const cx = +a.cx || 0, cy = +a.cy || 0, r = +a.r; if (!(r > 0)) return [];
  const k = r * K;
  return [['M', cx + r, cy], ['C', cx + r, cy + k, cx + k, cy + r, cx, cy + r], ['C', cx - k, cy + r, cx - r, cy + k, cx - r, cy],
    ['C', cx - r, cy - k, cx - k, cy - r, cx, cy - r], ['C', cx + k, cy - r, cx + r, cy - k, cx + r, cy], ['Z']];
}

const r4 = (v) => Math.round(v * 1e4) / 1e4;
function flat(segs, m) {
  const out = []; const T = (x, y) => [r4(m[0] * x + m[2] * y + m[4]), r4(m[1] * x + m[3] * y + m[5])];
  for (const s of segs) {
    if (s[0] === 'M') out.push(0, ...T(s[1], s[2]));
    else if (s[0] === 'L') out.push(1, ...T(s[1], s[2]));
    else if (s[0] === 'C') out.push(2, ...T(s[1], s[2]), ...T(s[3], s[4]), ...T(s[5], s[6]));
    else out.push(3);
  }
  return out;
}

const INHERIT = ['fill', 'stroke', 'stroke-width', 'fill-rule', 'clip-rule'];
// paint value: ink or none (the modules only ever paint the ink colour: currentColor or the colour passed in)
const painted = (v) => v !== undefined && v !== 'none' && v !== 'transparent';

function convert(svg) {
  const ops = [], clips = [], clipIds = {}, defsClip = {};
  // first pass: clipPath definitions (their children, in their own user space)
  for (const m of svg.matchAll(/<clipPath([^>]*)>([\s\S]*?)<\/clipPath>/g)) {
    const id = attrs(m[1]).id; defsClip[id] = m[2];
  }
  const body = svg.replace(/<defs[\s\S]*?<\/defs>/g, '').replace(/<clipPath[\s\S]*?<\/clipPath>/g, '');
  const stack = [{ m: I, a: { fill: 'black' }, clip: -1 }];
  const geom = (tag, a) => tag === 'path' ? parseD(a.d || '') : tag === 'rect' ? rectD(a) : tag === 'circle' ? circleD(a) : null;
  function clipIndex(ref, m) {
    const id = (ref.match(/url\(#([^)]+)\)/) || [])[1]; if (!id) return -1;
    const key = id + '|' + m.join(',');
    if (clipIds[key] !== undefined) return clipIds[key];
    const src = defsClip[id]; if (src === undefined) throw new Error('clip ' + id);
    const p = [];
    for (const e of src.matchAll(/<(path|rect|circle)([^>]*?)\/?>/g)) {
      const a = attrs(e[2]); const g = geom(e[1], a); p.push(...flat(g, mul(m, parseTransform(a.transform))));
    }
    clips.push(p); clipIds[key] = clips.length - 1; return clips.length - 1;
  }
  for (const t of body.matchAll(/<(\/?)(\w+)([^>]*?)(\/?)>/g)) {
    const [, close, tag, rest, self] = t;
    if (close) { if (tag === 'g' || tag === 'svg') stack.pop(); continue; }
    const top = stack[stack.length - 1], a = attrs(rest);
    const inh = { ...top.a }; for (const k of INHERIT) if (a[k] !== undefined) inh[k] = a[k];
    // style="color:..." only sets currentColor; ignore
    const m = mul(top.m, parseTransform(a.transform));
    let clip = top.clip;
    if (a['clip-path']) { if (clip >= 0) throw new Error('nested clip'); clip = clipIndex(a['clip-path'], m); }
    if (tag === 'svg' || tag === 'g') { if (!self) stack.push({ m, a: inh, clip }); continue; }
    const g = geom(tag, a); if (!g) throw new Error('element ' + tag);
    if (!g.length) continue;
    const p = flat(g, m), scale = Math.sqrt(Math.abs(m[0] * m[3] - m[1] * m[2]));
    if (painted(inh.fill)) ops.push({ t: inh['fill-rule'] === 'evenodd' ? 1 : 0, w: 0, c: clip, p });
    const w = (inh['stroke-width'] !== undefined ? +inh['stroke-width'] : 1) * scale;
    if (painted(inh.stroke) && w > 1e-4) ops.push({ t: 2, w: r4(w), c: clip, p });
  }
  return { ops, clips };
}

// back to SVG, for checking the conversion against the module (raster diff)
function toSVG(fr, color = '#000') {
  const d = (p) => { let s = '', i = 0; while (i < p.length) { const c = p[i++];
    if (c === 0) s += `M${p[i++]} ${p[i++]}`; else if (c === 1) s += `L${p[i++]} ${p[i++]}`;
    else if (c === 2) { s += `C${p.slice(i, i + 6).join(' ')}`; i += 6; } else s += 'Z'; } return s; };
  let defs = fr.clips.map((c, i) => `<clipPath id="c${i}"><path d="${d(c)}"/></clipPath>`).join('');
  const body = fr.ops.map((o) => {
    const cl = o.c >= 0 ? ` clip-path="url(#c${o.c})"` : '';
    return o.t === 2 ? `<path d="${d(o.p)}" fill="none" stroke="${color}" stroke-width="${o.w}" stroke-linecap="round" stroke-linejoin="round"${cl}/>`
      : `<path d="${d(o.p)}" fill="${color}" fill-rule="${o.t === 1 ? 'evenodd' : 'nonzero'}"${cl}/>`;
  }).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><defs>${defs}</defs>${body}</svg>`;
}

module.exports = { convert, toSVG, parseD };
