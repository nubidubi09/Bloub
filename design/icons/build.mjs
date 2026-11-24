// Builds four icon styles: svg/{soft,sharp,pixel,ascii}/*.svg + index.html. Run: node build.mjs
// soft:  32 grid, 2.5 stroke, square caps, G2 (continuous) corners
// sharp: same drawings, straight lines only, no rounding, circles become octagons
// pixel: the sharp set rasterized onto the 32x32 pixel grid, 2px lines
// ascii: monospace terminal glyphs
import { writeFileSync, mkdirSync, rmSync } from 'node:fs';

let SHARP = false, BLOUB = false;
const k = (soft, sharp) => (SHARP ? sharp : soft);
const f = n => +n.toFixed(2);

// G2 corner: curve starts 1.6r before the vertex, handles sit 0.36 of that from the vertex,
// so curvature ramps up from zero instead of jumping (the kink of a plain circular corner).
function poly(pts, closed = true) {
  const n = pts.length, out = [];
  for (let i = 0; i < n; i++) {
    const [x, y] = pts[i], r = SHARP ? 0 : pts[i][2] || 0;
    if (!r || (!closed && (i === 0 || i === n - 1))) { out.push([[x, y]]); continue; }
    const a = pts[(i - 1 + n) % n], b = pts[(i + 1) % n];
    const la = Math.hypot(a[0] - x, a[1] - y), lb = Math.hypot(b[0] - x, b[1] - y);
    const q = Math.min(r * 1.6, la / 2, lb / 2), c = q * 0.36;
    const ua = [(a[0] - x) / la, (a[1] - y) / la], ub = [(b[0] - x) / lb, (b[1] - y) / lb];
    out.push([[x + ua[0] * q, y + ua[1] * q], [x + ua[0] * c, y + ua[1] * c], [x + ub[0] * c, y + ub[1] * c], [x + ub[0] * q, y + ub[1] * q]]);
  }
  let d = '';
  out.forEach((s, i) => {
    d += (i ? 'L' : 'M') + f(s[0][0]) + ' ' + f(s[0][1]);
    if (s.length === 4) d += `C${f(s[1][0])} ${f(s[1][1])} ${f(s[2][0])} ${f(s[2][1])} ${f(s[3][0])} ${f(s[3][1])}`;
  });
  return `<path d="${d}${closed ? 'Z' : ''}"/>`;
}
const R = (x, y, w, h, r) => poly([[x, y, r], [x + w, y, r], [x + w, y + h, r], [x, y + h, r]]);
const O = pts => poly(pts, false);
const oct = (cx, cy, r) => { const s = r * 0.4142; return poly([[cx - s, cy - r], [cx + s, cy - r], [cx + r, cy - s], [cx + r, cy + s], [cx + s, cy + r], [cx - s, cy + r], [cx - r, cy + s], [cx - r, cy - s]]); };
const C = (cx, cy, r) => (SHARP ? oct(cx, cy, r) : `<circle cx="${cx}" cy="${cy}" r="${r}"/>`);
const P = d => `<path d="${d}"/>`;
const dot = (x, y) => `M${x} ${y}h0`; // zero-length + square cap = square dot
const S = (x, y, w, h) => `<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="currentColor" stroke="none"/>`;
const rot = (pts, deg) => { const t = deg * Math.PI / 180, c = Math.cos(t), s = Math.sin(t); return pts.map(([x, y, r]) => [16 + (x - 16) * c - (y - 16) * s, 16 + (x - 16) * s + (y - 16) * c, r]); };

// Bloub: his exact cloud (96 points from Bloub.swift, Catmull-Rom like his smooth()) and eye values, scaled from his 100 box.
const CP = [50,15.46,52.17,16.88,54.26,18.29,56.77,18.84,59.29,17.94,62.01,17.42,64.93,17.41,67.69,17.74,70.25,18.4,72.69,19.49,74.9,20.76,76.85,22.31,78.69,24.16,80.18,26.2,81.4,28.36,82.36,30.67,83.02,33.26,83.13,36.02,84.12,38.45,86.13,40.13,87.99,42.1,89.51,44.18,90.82,46.44,91.8,48.85,92.56,51.43,93,54.17,93.1,57.04,92.83,59.87,92.23,62.52,91.32,64.98,90.17,67.28,88.77,69.41,87.04,71.46,85.05,73.33,82.85,74.86,80.63,76.12,78.15,77.05,75.66,77.8,72.82,78.02,70.48,78.87,68.8,80.8,66.75,82.28,64.65,83.65,62.52,84.76,60.16,85.73,57.6,86.38,54.94,86.93,52.13,87.14,49.26,87.03,46.49,86.7,43.91,86.04,41.46,85.18,39.06,84.09,36.87,82.88,34.91,81.29,32.85,79.97,30.02,79.96,27.19,79.75,24.52,79.21,22.12,78.42,19.87,77.37,17.68,76.06,15.59,74.5,13.71,72.74,12,70.73,10.5,68.55,9.32,66.26,8.3,63.84,7.64,61.2,7.23,58.51,7.11,55.64,7.32,52.8,7.86,50.1,8.74,47.57,9.77,45.19,11.13,42.93,12.7,40.9,14.52,39.05,16.42,37.38,18.09,35.28,18.85,32.82,19.02,30,19.71,27.39,20.68,25.03,21.87,22.84,23.37,20.77,25.2,18.85,27.14,17.21,29.27,15.8,31.56,14.71,34,13.84,36.59,13.18,39.43,12.97,42.3,13.07,45.01,13.58,47.59,14.37];
const BS = 0.3, bx = x => f((x - 50.1) * BS + 16), by = y => f((y - 50.05) * BS + 16.5);
function cloudD() {
  const n = CP.length / 2, pt = i => [CP[(i % n) * 2], CP[(i % n) * 2 + 1]];
  let d = `M${bx(pt(0)[0])} ${by(pt(0)[1])}`;
  for (let i = 0; i < n; i++) {
    const a = pt(i + n - 1), b = pt(i), c = pt(i + 1), e = pt(i + 2);
    d += `C${bx(b[0] + (c[0] - a[0]) / 6)} ${by(b[1] + (c[1] - a[1]) / 6)} ${bx(c[0] - (e[0] - b[0]) / 6)} ${by(c[1] - (e[1] - b[1]) / 6)} ${bx(c[0])} ${by(c[1])}`;
  }
  return d + 'Z';
}
const MOODS = { // x, y, width, height, tilt per eye, from BloubEngine.moods
  idle: [[43.9, 44.8, 10, 20.4, -6], [62.9, 42.8, 10, 20.4, -6]], excited: [[40.5, 47.5, 15.5, 36, 14], [64, 51, 15.5, 36, 16]],
  wink: [[40.5, 45.2, 10.4, 20.5, 6], [62.5, 46.8, 21, 4.6, 5]], hmm: [[41.5, 47.5, 18, 4.6, -4], [62.5, 44, 9.6, 17.5, -6]],
  surprised: [[38, 48, 21, 21, 0], [62.5, 47.5, 21, 21, 0]], squint: [[43.9, 46.5, 12, 4.5, -4], [62.9, 44.5, 12, 4.5, -4]],
  lookUp: [[44.5, 39.5, 9.5, 17.5, -6], [63.5, 37.5, 9.5, 17.5, -6]],
};
const pill = (x, y, w, h, t) => `<rect x="${f(x - w / 2)}" y="${f(y - h / 2)}" width="${f(w)}" height="${f(h)}" rx="${f(Math.min(w, h) / 2)}" transform="rotate(${t} ${f(x)} ${f(y)})" fill="currentColor" stroke="none"/>`;
const bloubEyes = m => MOODS[m].map(([x, y, w, h, t]) => pill(bx(x), by(y), w * BS, h * BS, t)).join('');
// Bloub soft: every square dot becomes one of his tilted eye pills
const pillify = body => { let extra = ''; body = body.replace(/M(-?[\d.]+) (-?[\d.]+)h0/g, (_, x, y) => { extra += pill(+x, +y, 2.4, 4.6, -6); return ''; }); return body.replace(/<path d=""\/>/g, '') + extra; };

function star(cx, cy, ro, ri, n, r) {
  const pts = [];
  for (let i = 0; i < n * 2; i++) { const a = (-90 + i * 180 / n) * Math.PI / 180, d = i % 2 ? ri : ro; pts.push([cx + d * Math.cos(a), cy + d * Math.sin(a), r]); }
  return poly(pts);
}
function gear(cx, cy) {
  const pts = [];
  for (let i = 0; i < 8; i++) for (const [da, d] of [[-17, 9.5], [-9, 12.5], [9, 12.5], [17, 9.5]]) {
    const t = (i * 45 + da) * Math.PI / 180; pts.push([cx + d * Math.cos(t), cy + d * Math.sin(t), 0.8]);
  }
  return poly(pts);
}

function icons() {
  const bubble = poly([[4, 5, 4], [28, 5, 4], [28, 22, 4], [10, 22, 0], [4, 28, 1]]);
  const file = poly([[7, 4, 3], [19, 4, 0], [26, 11, 0], [26, 28, 3], [7, 28, 3]]) + O([[19, 4.5], [19, 11], [25.5, 11]]);
  const folder = poly([[3, 7, 3], [12, 7, 1.5], [15, 10, 1.5], [29, 10, 3], [29, 26, 3], [3, 26, 3]]);
  const win = R(3, 5, 26, 22, 4);
  const ring = C(16, 16, 12);
  const tray = O([[5, 20], [5, 27, 3], [27, 27, 3], [27, 20]]);
  const shield = k(P('M16 3.5L27 7.5V15C27 21.5 22.5 25.8 16 28.5C9.5 25.8 5 21.5 5 15V7.5Z'), poly([[5, 6], [27, 6], [27, 17], [16, 28], [5, 17]]));
  const eye = k(P('M3 16C6.5 10 10.5 7 16 7S25.5 10 29 16C25.5 22 21.5 25 16 25S6.5 22 3 16Z'), poly([[3, 16], [10, 9], [22, 9], [29, 16], [22, 23], [10, 23]])) + C(16, 16, 4);
  // wrench drawn upright on straight lines, then turned 45°; the radii give the soft version its G2 shape
  const wrench = poly(rot([[12, 4, 1], [12, 8, 0.8], [14, 10, 1], [18, 10, 1], [20, 8, 0.8], [20, 4, 1], [23, 7, 2.5], [23, 12, 2.5], [18, 17, 2], [18, 28, 1.5], [14, 28, 1.5], [14, 17, 2], [9, 12, 2.5], [9, 7, 2.5]], 45));

  const g = {
    'Chat and AI': {
      chat: bubble,
      'chat-new': bubble + P('M16 10v7M12.5 13.5h7'),
      thinking: bubble + P(`${dot(10.5, 13.5)}${dot(16, 13.5)}${dot(21.5, 13.5)}`),
      send: P('M16 27V6M8 14l8-8 8 8'),
      sparkle: k(P('M16 4C16 11 21 16 28 16C21 16 16 21 16 28C16 21 11 16 4 16C11 16 16 11 16 4Z'), P('M16 4v24M4 16h24M8 8l16 16M24 8L8 24')),
      agent: R(5, 10, 22, 17, 5) + P('M16 4.5v5.5M12 17v3M20 17v3'),
      subagents: C(16, 8, 3.5) + C(8, 24, 3.5) + C(24, 24, 3.5) + P('M14 11L10 20.5M18 11l4 9.5'),
      model: poly([[16, 3.5, 1.5], [27, 9.5, 1.5], [27, 22.5, 1.5], [16, 28.5, 1.5], [5, 22.5, 1.5], [5, 9.5, 1.5]]) + P('M6 10.3L16 16L26 10.3M16 16V27.5'),
      tokens: ring + C(16, 16, 6),
      usage: k(P('M5.6 23A12 12 0 1 1 26.4 23'), O([[5, 23], [5, 14], [11, 8], [21, 8], [27, 14], [27, 23]])) + P('M16 20l5-5'),
      context: poly([[16, 4, 1.5], [28, 10.5, 1.5], [16, 17, 1.5], [4, 10.5, 1.5]]) + P('M4 16.5L16 23L28 16.5M4 22L16 28.5L28 22'),
      memory: R(8, 8, 16, 16, 3) + P('M13 4v4M19 4v4M13 24v4M19 24v4M4 13h4M4 19h4M24 13h4M24 19h4'),
      prompt: R(4, 9, 24, 14, 4) + P('M11 13v6'),
      voice: R(12, 4, 8, 15, 4) + k(P('M7 15A9 9 0 0 0 25 15'), O([[7, 14], [7, 18], [11, 22], [21, 22], [25, 18], [25, 14]])) + P('M16 24v4'),
      attach: k(P('M16 20V9A3 3 0 0 1 22 9V22A6 6 0 0 1 10 22V12'), O([[16, 20], [16, 6], [22, 6], [22, 26], [10, 26], [10, 12]])),
      image: R(4, 6, 24, 20, 4) + C(21, 10.5, 2.25) + O([[4, 20], [6, 20], [11, 15], [16, 20], [20, 16], [24, 20], [28, 20]]),
      stop: R(4, 4, 24, 24, 6) + S(12, 12, 8, 8),
      regenerate: k(P('M24.66 21A10 10 0 1 1 25 11.62'), O([[24, 22], [20, 26], [12, 26], [6, 20], [6, 12], [12, 6], [20, 6], [26, 12]])) + k(P('M25 5.6v6h-6'), P('M26 5v7h-7')),
      copy: R(10, 10, 18, 18, 4) + O([[4, 21], [4, 4, 4], [21, 4]]),
      edit: poly([[20, 5, 1], [27, 12, 1], [12, 27, 0], [5, 27, 0], [5, 20, 0]]) + P('M16.5 8.5l7 7'),
      check: P('M6 16.5l6.5 6.5L26 9.5'),
    },
    'Code': {
      terminal: win + P('M9 12l4 4-4 4M16 20h7'),
      code: P('M11 10l-6 6 6 6M21 10l6 6-6 6M18 8l-4 16'),
      file,
      'file-code': file + P('M13.5 16l-3 3 3 3M18.5 16l3 3-3 3'),
      folder,
      'folder-plus': folder + P('M16 14v8M12 18h8'),
      diff: R(5, 4, 22, 24, 4) + P('M16 9v7M12.5 12.5h7M12.5 21h7'),
      branch: C(10, 7, 3) + C(10, 25, 3) + C(22, 10, 3) + P('M10 10v12') + k(P('M22 13C22 18 10 16 10 22'), O([[22, 13], [22, 15], [16, 21], [11, 21]])),
      merge: C(9, 7, 3) + C(9, 25, 3) + C(23, 19, 3) + P('M9 10v12') + k(P('M9 10C9 16 14 19 20 19'), O([[9, 10], [9, 13], [15, 19], [20, 19]])),
      commit: C(16, 16, 5) + P('M3 16h6M23 16h6'),
      'pull-request': C(9, 7, 3) + C(9, 25, 3) + C(23, 25, 3) + P('M9 10v12') + O([[23, 22], [23, 9, 3], [15, 9]]) + P('M18.5 5.5L15 9l3.5 3.5'),
      bug: R(9, 12, 14, 16, 6) + k(P('M12 9.5a4 4 0 0 1 8 0Z'), poly([[12, 9.5], [12, 7.5], [14, 5.5], [18, 5.5], [20, 7.5], [20, 9.5]])) + P('M4 16h5M23 16h5M4 23h5M23 23h5'),
      test: poly([[13, 4, 0], [19, 4, 0], [19, 12, 1], [26, 19, 2], [26, 28, 2], [6, 28, 2], [6, 19, 2], [13, 12, 1]]) + P('M10.5 4h11M6 21h20'),
      run: poly([[9, 5, 2], [26, 16, 2], [9, 27, 2]]),
      pause: R(8, 5, 5, 22, 1.5) + R(19, 5, 5, 22, 1.5),
      search: C(14, 14, 9) + P('M21 21l7 7'),
      loading: k(P('M16 4A12 12 0 1 1 4 16'), O([[16, 4], [21, 4], [28, 11], [28, 21], [21, 28], [11, 28], [4, 21], [4, 16]])),
      braces: k(P('M12 5C9 5 8 6.5 8 9v3c0 2-1 4-3 4 2 0 3 2 3 4v3c0 2.5 1 4 4 4M20 5c3 0 4 1.5 4 4v3c0 2 1 4 3 4-2 0-3 2-3 4v3c0 2.5-1 4-4 4'),
        O([[12, 5], [9, 5], [9, 14], [7, 16], [9, 18], [9, 27], [12, 27]]) + O([[20, 5], [23, 5], [23, 14], [25, 16], [23, 18], [23, 27], [20, 27]])),
      command: R(4, 4, 24, 24, 6) + P('M19 10l-6 12'),
    },
    'Tools and system': {
      tool: wrench,
      connector: P('M12 4v6M20 4v6M16 23v6') + k(P('M7 10h18v5A9 9 0 0 1 7 15Z'), poly([[7, 10], [25, 10], [25, 16], [19, 22], [13, 22], [7, 16]])),
      plugins: R(4, 4, 10, 10, 2.5) + R(4, 18, 10, 10, 2.5) + R(18, 18, 10, 10, 2.5) + poly([[23, 3.5, 1.5], [28.5, 9, 1.5], [23, 14.5, 1.5], [17.5, 9, 1.5]]),
      web: ring + P('M4 16h24') + k('<ellipse cx="16" cy="16" rx="5" ry="12"/>', poly([[16, 4], [20, 8], [20, 24], [16, 28], [12, 24], [12, 8]])),
      database: k(P('M5 8C5 5.8 9.9 4 16 4S27 5.8 27 8 22.1 12 16 12 5 10.2 5 8ZM5 8V24C5 26.2 9.9 28 16 28S27 26.2 27 24V8M5 16C5 18.2 9.9 20 16 20S27 18.2 27 16'),
        R(5, 4, 22, 24, 0) + P('M5 11h22M5 19.5h22')),
      server: R(4, 4, 24, 10, 3) + R(4, 18, 24, 10, 3) + P(`${dot(9, 9)}${dot(9, 23)}`),
      cloud: k(P('M9.5 25H23A6 6 0 0 0 24 13.1A8.5 8.5 0 0 0 8 14.5A5.3 5.3 0 0 0 9.5 25Z'), poly([[8, 25], [5, 22], [5, 18], [8, 15], [10, 15], [15, 10], [20, 10], [24, 14], [25, 14], [28, 17], [28, 22], [25, 25]])),
      upload: P('M16 20V5M9 12l7-7 7 7') + tray,
      download: P('M16 5v15M9 13l7 7 7-7') + tray,
      key: C(10, 22, 6) + P('M14.5 17.5L27 5M22 10l4 4M18 14l3 3'),
      lock: R(6, 14, 20, 14, 4) + k(P('M10 14V10A6 6 0 0 1 22 10v4'), O([[10, 14], [10, 8], [12, 6], [20, 6], [22, 8], [22, 14]])) + P('M16 19v4'),
      permissions: shield,
      'permissions-ok': shield + P('M11 16l3.5 3.5L21 13'),
      review: eye,
      'review-off': eye + P('M5 5l22 22'),
      link: k(P('M13 19l6-6M17 9.5L19.5 7A5.3 5.3 0 0 1 27 14.5L24.5 17M15 22.5L12.5 25A5.3 5.3 0 0 1 5 17.5L7.5 15'),
        P('M12 20l8-8') + O([[17, 9], [21, 5], [27, 11], [23, 15]]) + O([[9, 17], [5, 21], [11, 27], [15, 23]])),
      skill: poly([[18, 3, 1], [6, 18, 1], [15, 18, 0], [13, 29, 1], [26, 13, 1], [17, 13, 0]]),
    },
    'Status and workflow': {
      plan: O([[11, 6], [6, 6, 4], [6, 28, 4], [26, 28, 4], [26, 6, 4], [21, 6]]) + R(11, 3.5, 10, 5, 1.5) + P('M11 15h10M11 21h6'),
      task: R(4, 4, 24, 24, 6) + P('M10 16.5l4 4 8-8'),
      success: ring + P('M11 16.5l3.5 3.5 7-7'),
      error: ring + P('M12 12l8 8M20 12l-8 8'),
      warning: k(poly([[16, 4, 2.5], [28.5, 26.5, 2.5], [3.5, 26.5, 2.5]]), poly([[16, 3], [29, 16], [16, 29], [3, 16]])) + P(k(`M16 12v5.5${dot(16, 22)}`, `M16 9v8${dot(16, 22)}`)),
      info: ring + P(`M16 15v7${dot(16, 10.5)}`),
      clock: ring + P('M16 9v7l5 3'),
      history: k(P('M7.34 21A10 10 0 1 0 7 11.62'), O([[8, 22], [12, 26], [20, 26], [26, 20], [26, 12], [20, 6], [12, 6], [6, 12]])) + k(P('M7 5.6v6h6M16 10.5v5.5l4 2.5'), P('M6 5v7h7M16 10v6h5')),
      calendar: R(4, 6, 24, 22, 4) + P('M4 13h24M11 3v6M21 3v6'),
      loop: k(P('M5 15v-1a5 5 0 0 1 5-5h16M27 17v1a5 5 0 0 1-5 5H6'), O([[5, 15], [5, 13], [9, 9], [26, 9]]) + O([[27, 17], [27, 19], [23, 23], [6, 23]])) + P('M22 5l4 4-4 4M10 27l-4-4 4-4'),
      undo: P('M10 5L5 10l5 5') + k(P('M5 10h14a8 8 0 0 1 0 16h-7'), O([[5, 10], [19, 10], [26, 17], [26, 19], [19, 26], [12, 26]])),
      redo: P('M22 5l5 5-5 5') + k(P('M27 10H13a8 8 0 0 0 0 16h7'), O([[27, 10], [13, 10], [6, 17], [6, 19], [13, 26], [20, 26]])),
      fork: C(9, 7, 3) + C(23, 7, 3) + C(16, 25, 3) + P('M16 16v6') + k(P('M9 10v1a5 5 0 0 0 5 5h4a5 5 0 0 0 5-5v-1'), O([[9, 10], [9, 12], [13, 16], [19, 16], [23, 12], [23, 10]])),
      notification: k(P('M9 14A7 7 0 0 1 23 14v7l3 3H6l3-3Z'), poly([[9, 22], [9, 11], [13, 7], [19, 7], [23, 11], [23, 22], [26, 25], [6, 25]])) + P('M13 28.5h6'),
    },
    'Interface': {
      home: poly([[4, 13, 1.5], [16, 4, 1.5], [28, 13, 1.5], [28, 28, 3], [4, 28, 3]]) + O([[13, 28], [13, 20, 1.5], [19, 20, 1.5], [19, 28]]),
      sidebar: win + P('M12 5v22'),
      'split-view': win + P('M16 5v22'),
      settings: gear(16, 16) + C(16, 16, 4),
      sliders: C(17, 10, 3.5) + C(11, 22, 3.5) + P('M4 10h8.5M21.5 10H28M4 22h2.5M15.5 22H28'),
      menu: P('M4 9h24M4 16h24M4 23h24'),
      list: C(5.5, 7, 2.2) + C(5.5, 16, 2.2) + C(5.5, 25, 2.2) + P('M12 7h16M12 16h16M12 25h16'), // dots and lines: Ben's header button, 24 Nov
      more: P(`${dot(8, 16)}${dot(16, 16)}${dot(24, 16)}`),
      plus: P('M16 5v22M5 16h22'),
      return: P('M13 12l-6 7 6 7') + k(P('M26 6v9a4 4 0 0 1-4 4H7'), O([[26, 6], [26, 15], [22, 19], [7, 19]])), // the return arrow: queue a message (Ben, 24 Nov)
      minus: P('M5 16h22'),
      close: P('M7 7l18 18M25 7L7 25'),
      'chevron-down': P('M8 12l8 8 8-8'),
      'chevron-right': P('M12 8l8 8-8 8'),
      'arrow-right': P('M5 16h20M18 9l7 7-7 7'),
      'chevron-left': P('M20 8l-8 8 8 8'),
      'chevron-up': P('M8 20l8-8 8 8'),
      'chevrons-up-down': P('M10 12l6-6 6 6M10 20l6 6 6-6'),
      'sidebar-right': win + P('M20 5v22'),
      help: ring + P(k(`M12.5 12.5A3.5 3.5 0 1 1 17.5 15.7C16.6 16.2 16 16.9 16 18v.5${dot(16, 22.5)}`, `M12 12V9h8v6h-4v3${dot(16, 23)}`)),
      laptop: R(6, 7, 20, 14, 2.5) + P('M3 25h26'),
      'file-plus': file + P('M16 15v8M12 19h8'),
      external: O([[13, 6], [6, 6, 3], [6, 26, 3], [26, 26, 3], [26, 19]]) + P('M18 6h8v8M26 6L15 17'),
      trash: P('M4 8h24M12 8V4.5h8V8') + poly([[7, 8, 0], [25, 8, 0], [24, 28, 3], [8, 28, 3]]) + P('M13 13v10M19 13v10'),
      filter: poly([[4, 6, 2], [28, 6, 2], [19, 16, 1], [19, 27, 1], [13, 27, 1], [13, 16, 1]]),
      sort: P('M9 5v21M4 21l5 5 5-5M23 26V5M18 10l5-5 5 5'),
      expand: P('M5 12V5h7M20 5h7v7M27 20v7h-7M12 27H5v-7'),
      bookmark: poly([[7, 4, 3], [25, 4, 3], [25, 27, 1], [16, 20, 1], [7, 27, 1]]),
      star: star(16, 16.8, 12.5, 5.5, 5, 1),
      user: C(16, 11, 6) + k(P('M5 28C5 23 10 19 16 19S27 23 27 28'), O([[5, 28], [5, 24], [9, 20], [23, 20], [27, 24], [27, 28]])),
      team: C(12, 11, 5) + k(P('M3 27C3 22.5 7 19 12 19S21 22.5 21 27M20 6.5A5 5 0 0 1 20 15.5M23.5 19.5C26 20.7 27.5 23.5 27.5 27'),
        O([[3, 27], [3, 24], [7, 20], [17, 20], [21, 24], [21, 27]]) + O([[20, 6], [21, 6], [24, 9], [24, 12], [21, 15], [20, 15]]) + O([[24, 20], [27, 23], [27, 27]])),
      'sign-out': O([[13, 5], [6, 5, 3], [6, 27, 3], [13, 27]]) + P('M14 16h12M20 10l6 6-6 6'),
      shortcut: k(P('M12 12V8.5A3.5 3.5 0 1 0 8.5 12H23.5A3.5 3.5 0 1 0 20 8.5V23.5A3.5 3.5 0 1 0 23.5 20H8.5A3.5 3.5 0 1 0 12 23.5Z'), P('M12 12V6H6v6h20V6h-6v20h6v-6H6v6h6Z')),
      keyboard: R(3, 7, 26, 18, 4) + P(`${dot(8.5, 12.5)}${dot(13.5, 12.5)}${dot(18.5, 12.5)}${dot(23.5, 12.5)}M10 19.5h12`),
      light: C(16, 16, 5.5) + P('M16 3v3M16 26v3M3 16h3M26 16h3M6.8 6.8l2.1 2.1M23.1 23.1l2.1 2.1M6.8 25.2l2.1-2.1M23.1 8.9l2.1-2.1'),
      dark: k(P('M26.5 19A11 11 0 1 1 13 5.5A8.5 8.5 0 0 0 26.5 19Z'), poly([[15, 4], [11, 4], [4, 11], [4, 21], [11, 28], [21, 28], [27, 22], [18, 22], [12, 16], [12, 10], [15, 7]])),
      mention: C(16, 16, 5) + k(P('M21 11v7a3.5 3.5 0 0 0 7 0v-2A12 12 0 1 0 22 26.4'),
        O([[21, 11], [21, 19], [23, 21], [26, 21], [28, 19], [28, 11], [21, 4], [11, 4], [4, 11], [4, 21], [11, 28], [22, 28]])),
    },
  };
  if (BLOUB) {
    g['Chat and AI'].agent = `<path d="${cloudD()}"/>` + bloubEyes('idle');
    g['Chat and AI'].prompt = R(4, 9, 24, 14, 4) + pill(11, 16, 2.6, 6.5, -6);
    for (const grp of Object.values(g)) for (const n in grp) grp[n] = pillify(grp[n]);
  }
  return g;
}

// Bloub ink: closed shapes become solid; details inside them are cut out; lines crossing a solid get a gap around them.
// Built as a mask so the cut-outs are truly transparent on any background.
function pathPoints(d) {
  const t = d.match(/[A-Za-z]|-?\d*\.?\d+(?:e-?\d+)?/g), n = { M: 2, L: 2, H: 1, V: 1, C: 6, S: 4, Q: 4, T: 2, A: 7, Z: 0 };
  const pts = []; let i = 0, x = 0, y = 0, sx = 0, sy = 0, cmd = 'M';
  while (i < t.length) {
    if (/[A-Za-z]/.test(t[i])) cmd = t[i++];
    const U = cmd.toUpperCase(), rel = cmd !== U, a = t.slice(i, i + n[U]).map(Number); i += n[U];
    if (U === 'Z') { x = sx; y = sy; continue; }
    const ox = rel ? x : 0, oy = rel ? y : 0;
    if (U === 'H') x = a[0] + ox; else if (U === 'V') y = a[0] + oy;
    else if (U === 'A') { x = a[5] + ox; y = a[6] + oy; }
    else { for (let j = 0; j < a.length - 2; j += 2) pts.push([a[j] + ox, a[j + 1] + oy]); x = a[a.length - 2] + ox; y = a[a.length - 1] + oy; }
    pts.push([x, y]);
    if (U === 'M') { sx = x; sy = y; cmd = rel ? 'l' : 'L'; }
  }
  return pts;
}
const box = pts => [Math.min(...pts.map(p => p[0])), Math.min(...pts.map(p => p[1])), Math.max(...pts.map(p => p[0])), Math.max(...pts.map(p => p[1]))];
const inside = (a, b) => a[0] >= b[0] - 0.01 && a[1] >= b[1] - 0.01 && a[2] <= b[2] + 0.01 && a[3] <= b[3] + 0.01;
const LINE_ONLY = new Set(['shortcut', 'mention']);
function ink(name, body) {
  const items = [];
  for (const [, tag, attrs] of body.matchAll(/<(path|circle|ellipse|rect)\s([^>]*?)\/>/g)) {
    const num = k2 => +(attrs.match(new RegExp(`(?:^|\\s)${k2}="([^"]+)"`)) || [])[1];
    if (tag === 'path') {
      for (const sub of attrs.match(/d="([^"]+)"/)[1].split(/(?=M)/)) {
        const closed = /[Zz]\s*$/.test(sub) && !LINE_ONLY.has(name);
        items.push({ kind: closed ? 'solid' : 'line', el: `<path d="${sub}"`, bb: box(pathPoints(sub)) });
      }
    } else if (tag === 'rect' && attrs.includes('fill="currentColor"')) {
      items.push({ kind: 'fill', el: `<rect ${attrs.replace(/ fill="currentColor" stroke="none"/, '')}`, bb: [num('x'), num('y'), num('x') + num('width'), num('y') + num('height')] });
    } else if (tag === 'circle') {
      const [cx, cy, r] = [num('cx'), num('cy'), num('r')];
      items.push({ kind: LINE_ONLY.has(name) ? 'line' : 'solid', el: `<circle ${attrs}`, bb: [cx - r, cy - r, cx + r, cy + r] });
    } else if (tag === 'ellipse') {
      const [cx, cy, rx, ry] = [num('cx'), num('cy'), num('rx'), num('ry')];
      items.push({ kind: 'solid', el: `<ellipse ${attrs}`, bb: [cx - rx, cy - ry, cx + rx, cy + ry] });
    }
  }
  const solids = items.filter(o => o.kind === 'solid');
  const outer = solids.filter(o => !solids.some(p => p !== o && inside(o.bb, p.bb)));
  const within = o => outer.some(p => p !== o && inside(o.bb, p.bb));
  const crosses = o => outer.some(p => o.bb[0] - 1.25 < p.bb[2] - 1.5 && o.bb[2] + 1.25 > p.bb[0] + 1.5 && o.bb[1] - 1.25 < p.bb[3] - 1.5 && o.bb[3] + 1.25 > p.bb[1] + 1.5);
  let m = outer.map(o => `${o.el} fill="#fff" stroke="#fff"/>`).join('');
  for (const o of items) {
    if (outer.includes(o)) continue;
    if (o.kind === 'fill') m += `${o.el} fill="${within(o) ? '#000' : '#fff'}" stroke="none"/>`;
    else if (within(o)) m += `${o.el} fill="none" stroke="#000"/>`;
    else { if (crosses(o)) m += `${o.el} fill="none" stroke="#000" stroke-width="6" stroke-linecap="butt"/>`; m += `${o.el} fill="none" stroke="#fff"/>`; }
  }
  return `<mask id="ink-${name}" maskUnits="userSpaceOnUse" x="0" y="0" width="32" height="32">${m}</mask><rect width="32" height="32" fill="currentColor" stroke="none" mask="url(#ink-${name})"/>`;
}
const moodIcon = (status, mood) => `<mask id="mood-${status}" maskUnits="userSpaceOnUse" x="0" y="0" width="32" height="32"><path d="${cloudD()}" fill="#fff" stroke="none"/>${bloubEyes(mood).replace(/fill="currentColor"/g, 'fill="#000"')}</mask><rect width="32" height="32" fill="currentColor" stroke="none" mask="url(#mood-${status})"/>`;

// ASCII: terminal glyphs. "\n" makes two lines.
const ascii = {
  chat: '[~]', 'chat-new': '[+]', thinking: '...', send: '^', sparkle: '*', agent: '[oo]', subagents: ' o\no o', model: '[#]',
  tokens: '#', usage: '%', context: '[=]', memory: 'mem', prompt: '[|]', voice: ')))', attach: '&', image: '[^]', stop: '[]',
  regenerate: '<~', copy: 'cp', edit: 'ed', check: 'ok',
  terminal: '>_', code: '</>', file: '[f]', 'file-code': '{f}', folder: 'dir', 'folder-plus': 'd+', diff: '+/-', branch: '-<',
  merge: '>-', commit: '-o-', 'pull-request': 'PR', bug: 'bug', test: 'tst', run: '|>', pause: '||', search: '?', loading: '|/-',
  braces: '{}', command: '/',
  tool: 'fn', connector: '=[', plugins: 'ext', web: 'www', database: 'db', server: 'srv', cloud: '(~)', upload: 'up', download: 'dn',
  key: 'o-+', lock: '***', permissions: 'rwx', 'permissions-ok': '+x', review: '(o)', 'review-off': '(-)', link: '~>', skill: '/s',
  plan: '1.\n2.', task: '[x]', success: '[ok]', error: 'ERR', warning: '!', info: 'i', clock: '0:00', history: '^R', calendar: 'd/m',
  loop: 'for', undo: '^Z', redo: '^Y', fork: 'Y', notification: '(!)',
  home: '~', sidebar: '[| ]', 'split-view': '[|]', settings: 'cfg', sliders: 'o=\n=o', menu: '=', list: ':=', return: '<-', more: '::', plus: '+', minus: '-',
  close: 'x', 'chevron-down': 'v', 'chevron-right': '>', 'arrow-right': '->', 'chevron-left': '<', 'chevron-up': '^', 'chevrons-up-down': '^v', 'sidebar-right': '[ |]', help: '?!', laptop: 'mac', 'file-plus': 'f+', external: '[->', trash: 'rm', filter: 'grep',
  sort: 'a-z', expand: '<>', bookmark: '[*]', star: '<*>', user: 'usr', team: 'grp', 'sign-out': 'exit', shortcut: 'cmd',
  keyboard: 'kbd', light: 'O', dark: ')', mention: '@',
};
const esc = s => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
function asciiBody(str) {
  const lines = str.split('\n'), n = Math.max(...lines.map(l => l.length));
  const size = f(Math.min(lines.length > 1 ? 13 : 20, 29 / (n * 0.6)));
  return lines.map((l, i) => `<text x="16" y="${f(16 + (i - (lines.length - 1) / 2) * size * 1.05)}" text-anchor="middle" dominant-baseline="central" font-size="${size}" xml:space="preserve">${esc(l)}</text>`).join('');
}

// Pixel: rasterize a sharp body onto the 32x32 grid. Every point snaps to a whole pixel so lines come out 2px.
function pixelate(body) {
  if (/<(circle|ellipse)|[CcAaSsQq]/.test(body.replace(/<rect[^>]*>/g, '').replace(/<path d="|"\/>/g, ''))) throw new Error('curve in sharp body: ' + body.slice(0, 80));
  const segs = [], pts = [], fills = [], s = Math.round;
  for (const [, d] of body.matchAll(/<path d="([^"]+)"/g)) {
    const t = d.match(/[MLHVZmlhvz]|-?\d*\.?\d+/g);
    let i = 0, cmd = null, x = 0, y = 0, sx = 0, sy = 0;
    const num = () => +t[i++];
    while (i < t.length) {
      if (/[A-Za-z]/.test(t[i])) cmd = t[i++];
      let nx = x, ny = y;
      switch (cmd) {
        case 'M': case 'L': nx = num(); ny = num(); break;
        case 'm': case 'l': nx = x + num(); ny = y + num(); break;
        case 'H': nx = num(); break; case 'h': nx = x + num(); break;
        case 'V': ny = num(); break; case 'v': ny = y + num(); break;
        case 'Z': case 'z': nx = sx; ny = sy; break;
        default: throw new Error('bad path ' + d);
      }
      if (cmd === 'M' || cmd === 'm') { sx = nx; sy = ny; cmd = cmd === 'M' ? 'L' : 'l'; }
      else segs.push([s(x), s(y), s(nx), s(ny)]);
      pts.push([s(nx), s(ny)]);
      x = nx; y = ny;
    }
  }
  for (const [, a] of body.matchAll(/<rect ([^>]+)>/g)) {
    const g = n => +a.match(new RegExp(` ?${n}="([^"]+)"`))[1]; fills.push([g('x'), g('y'), g('width'), g('height')]);
  }
  const on = (px, py) => {
    for (const [x, y, w, h] of fills) if (px > x && px < x + w && py > y && py < y + h) return true;
    for (const [x, y] of pts) if (Math.abs(px - x) < 1 && Math.abs(py - y) < 1) return true;
    for (const [x1, y1, x2, y2] of segs) {
      const dx = x2 - x1, dy = y2 - y1, L = Math.hypot(dx, dy); if (!L) continue;
      const u = ((px - x1) * dx + (py - y1) * dy) / L, v = Math.abs((px - x1) * dy - (py - y1) * dx) / L;
      if (u >= 0 && u <= L && v < (dx && dy ? 0.75 : 1)) return true; // thinner test on slants keeps them 2px stairs
    }
    return false;
  };
  let d = '';
  for (let r = 0; r < 32; r++) for (let c = 0; c < 32;) {
    if (!on(c + 0.5, r + 0.5)) { c++; continue; }
    const st = c; while (c < 32 && on(c + 0.5, r + 0.5)) c++;
    d += `M${st} ${r}h${c - st}v1h-${c - st}z`;
  }
  return `<path d="${d}"/>`;
}

const ATTR = 'fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="square" stroke-linejoin="miter" stroke-miterlimit="2"';
const styles = {
  soft: { label: 'Soft', note: 'G2 corners &middot; 2.5 px stroke', attr: ATTR },
  sharp: { label: 'Sharp', note: 'straight lines &middot; no rounding', attr: ATTR },
  pixel: { label: 'Pixel', note: '32 &times; 32 bitmap &middot; 2 px lines', attr: 'fill="currentColor" shape-rendering="crispEdges"' },
  bloub: { label: 'Bloub soft', note: 'soft set · Bloub eye pills as dots', attr: ATTR },
  ink: { label: 'Bloub ink', note: 'solid shapes · cut-out details', attr: ATTR },
  moods: { label: 'Bloub moods', note: 'agent status from Bloub’s real moods', attr: ATTR },
  ascii: { label: 'ASCII', note: 'monospace glyphs', attr: `fill="currentColor" font-family="'JetBrains Mono',ui-monospace,Menlo,Consolas,monospace" font-weight="700" style="font-variant-ligatures:none"` },
};
SHARP = false; const soft = icons();
SHARP = true; const sharp = icons();
SHARP = false; BLOUB = true; const bloub = icons(); BLOUB = false;
const sets = { soft, sharp, pixel: {}, ascii: {}, bloub, ink: {},
  moods: { 'Bloub moods': { ready: moodIcon('ready', 'idle'), listening: moodIcon('listening', 'surprised'), thinking: moodIcon('thinking', 'squint'),
    searching: moodIcon('searching', 'lookUp'), done: moodIcon('done', 'wink'), 'needs-you': moodIcon('needs-you', 'hmm'), greeting: moodIcon('greeting', 'excited') } } };
for (const g in bloub) sets.ink[g] = Object.fromEntries(Object.entries(bloub[g]).map(([n, b]) => [n, ink(n, b)]));
for (const g in sharp) {
  sets.pixel[g] = Object.fromEntries(Object.entries(sharp[g]).map(([n, b]) => [n, pixelate(b)]));
  sets.ascii[g] = Object.fromEntries(Object.keys(sharp[g]).map(n => { if (!ascii[n]) throw new Error('no ascii for ' + n); return [n, asciiBody(ascii[n])]; }));
}

const wrap = (attr, body, extra = '') => `<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32" ${attr}${extra}>${body}</svg>`;
rmSync('svg', { recursive: true, force: true });
let count = 0, panels = '';
for (const [key, st] of Object.entries(styles)) {
  mkdirSync(`svg/${key}`, { recursive: true });
  let sections = '';
  for (const [group, list] of Object.entries(sets[key])) {
    let cells = '';
    for (const [name, body] of Object.entries(list)) {
      count++;
      writeFileSync(`svg/${key}/${name}.svg`, wrap(st.attr, body) + '\n');
      const sv = wrap(st.attr, body, ' aria-hidden="true"');
      cells += `<figure class="cell"><div class="pair"><div class="tile ink">${sv}</div><div class="tile paper">${sv}</div></div><figcaption>${name}</figcaption></figure>`;
    }
    sections += `<section><h2>${group} <span>${Object.keys(list).length}</span></h2><div class="grid">${cells}</div></section>`;
  }
  panels += `<div class="panel" data-style="${key}"${key === 'soft' ? '' : ' hidden'}>${sections}</div>`;
}


const html = `<title>AI App Icon Set</title>
<meta name="claude:viewport-fit-sides" content="cover">
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500&family=JetBrains+Mono:wght@400;700&display=swap">
<style>
/* Layout: a specimen sheet; every icon sits as a pair, black tile beside white tile, grouped by job, one style at a time. */
:root{--bg:#f6f6f5;--fg:#111112;--muted:#6b6b70;--line:#e3e3e1;--ink:#000;--paper:#fff;
--sans:Inter,system-ui,-apple-system,sans-serif;--mono:"JetBrains Mono",ui-monospace,Menlo,monospace}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#0e0e10;--fg:#f2f2f3;--muted:#8d8d93;--line:#26262a;color-scheme:dark}}
:root[data-theme="dark"]{--bg:#0e0e10;--fg:#f2f2f3;--muted:#8d8d93;--line:#26262a;color-scheme:dark}
body{background:var(--bg);color:var(--fg);font-family:var(--sans);padding-block:40px 64px;padding-left:max(16px,env(safe-area-inset-left,0px));padding-right:max(16px,env(safe-area-inset-right,0px))}
main{max-width:1180px;margin:0 auto;display:flex;flex-direction:column;gap:40px}
header{display:flex;flex-direction:column;gap:14px}
h1{font-size:28px;font-weight:500;margin:0;letter-spacing:-.01em;text-wrap:balance}
.spec{font-family:var(--mono);font-size:12px;color:var(--muted);display:flex;flex-wrap:wrap;gap:6px 18px;margin:0}
.bar{display:flex;flex-wrap:wrap;gap:8px 24px;align-items:center;font-size:13px;color:var(--muted)}
.seg{display:flex;flex-wrap:wrap;gap:6px;align-items:center}
.seg button{font:inherit;font-family:var(--mono);font-size:12px;color:var(--fg);background:none;border:1px solid var(--line);border-radius:6px;padding:5px 11px;cursor:pointer}
.seg button[aria-pressed="true"]{background:var(--fg);color:var(--bg);border-color:var(--fg)}
.seg button:focus-visible{outline:2px solid var(--fg);outline-offset:2px}
.panel{display:flex;flex-direction:column;gap:48px}.panel[hidden]{display:none}
section{display:flex;flex-direction:column;gap:16px}
h2{font-size:15px;font-weight:500;margin:0;padding-bottom:10px;border-bottom:1px solid var(--line)}
h2 span{font-family:var(--mono);font-size:12px;color:var(--muted);font-weight:400;margin-left:6px}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(132px,1fr));gap:20px 12px}
.cell{margin:0;display:flex;flex-direction:column;gap:8px;min-width:0}
.pair{display:grid;grid-template-columns:1fr 1fr;border-radius:12px;overflow:hidden;border:1px solid var(--line)}
.tile{aspect-ratio:1;display:grid;place-items:center;max-width:100%}
.ink{background:var(--ink);color:#fff}.paper{background:var(--paper);color:#000}
.tile svg{width:var(--s,32px);height:var(--s,32px)}
figcaption{font-family:var(--mono);font-size:12px;color:var(--muted);overflow-wrap:anywhere}
</style>
<main>
<header>
<h1>AI app icon set</h1>
<p class="spec"><span>${count} icons</span><span>${Object.keys(styles).length} styles</span><span>32 px grid</span><span id="note">${styles.soft.note}</span></p>
<div class="bar">
<div class="seg" role="group" aria-label="Style">${Object.entries(styles).map(([k2, st], i) => `<button type="button" id="st-${k2}" data-style="${k2}" data-note="${st.note}" aria-pressed="${i === 0}">${st.label}</button>`).join('')}</div>
<div class="seg" role="group" aria-label="Preview size">Size ${[16, 24, 32, 48].map(n => `<button type="button" id="s${n}" data-s="${n}" aria-pressed="${n === 32}">${n}</button>`).join('')}</div>
</div>
</header>
${panels}
</main>
<script>
const press=(sel,b)=>document.querySelectorAll(sel).forEach(o=>o.setAttribute('aria-pressed',o===b));
document.querySelectorAll('[data-s]').forEach(b=>b.onclick=()=>{document.documentElement.style.setProperty('--s',b.dataset.s+'px');press('[data-s]',b)});
const show=k=>{const b=document.getElementById('st-'+k);if(!b)return;document.querySelectorAll('.panel').forEach(p=>p.hidden=p.dataset.style!==k);press('button[data-style]',b);document.getElementById('note').textContent=b.dataset.note};
document.querySelectorAll('button[data-style]').forEach(b=>b.onclick=()=>{show(b.dataset.style);history.replaceState(null,'','#'+b.dataset.style)});
show(location.hash.slice(1)||'soft');
</script>
`;
writeFileSync('index.html', html);
console.log(count, 'icons in', Object.keys(styles).length, 'styles');
