// the creases that head_skin.lua has on all heads: where skin folds when an expression pushes it together, and how much of that stays with
// age. They are the lines of the head of https://github.com/EddizEge/nobody (MIT, (c) 2026 Ediz Ege Mercan), laid over the head of makehuman.
// Lines that are too short and those next to the nose and between the brows are left out, see material/skin_detail.lua for the latter
//
// FOLDS=<folder> luajit glw --3d --background --exit-on-error --no-audio lua addons/goluwa-assets/models/body/source/head_folds.lua
// node head_folds.ts <folder of nobody> <folder>
// and the first one again, which writes textures/body/head_folds.dds and head_folds_depth.dds
import { readFileSync, writeFileSync } from 'node:fs';

const root = process.argv[2], dir = process.argv[3], im = (p: string) => import(root + '/src/' + p);
const { kafaKur, yasKonum } = await im('kafes/kafa.ts'), { ADAM } = await im('sozlesme/kisi.ts'), { yuzKur } = await im('doku/basta.ts'), { kirisikKur } = await im('doku/kirisik.ts');
const PAIRS: number[][] = [ // across, down | across, up
  [0, 357, 0, 298], [0, 394, 0, 281], [0, 430, 0, 259], [0, 468, 0, 235], [0, 498, 0, 213.7], [0, 521, 0, 201.4], [0, 545, 0, 193.5], [0, 555, 0, 189], [0, 572, 0, 179.2], [0, 594, 0, 171.4], [0, 608, 0, 161.7], [0, 622, 0, 153.2], [0, 640, 0, 145.6],
  [40, 550, 29.6, 189.7], [33, 550.5, 25.5, 190.4], [19, 524, 18.9, 200.5], [8, 520, 6.8, 202.8], [22, 570, 13.2, 181.1],
  [33, 480, 28.5, 231], [30, 492, 27, 221], [17, 486, 12, 223], [27, 466, 23, 244], [11, 430, 8, 259.1],
  [46.5, 409, 29.1, 269.9], [90, 405, 52.3, 268.6], [71.5, 394, 38.5, 277.6], [59, 397, 33, 275.6], [82, 397, 45.2, 274.7], [75, 417, 45, 263.2], [61, 417, 37.9, 266.1], [84.5, 414, 50.5, 263.8], [73, 384, 37, 283.7], [94, 387, 51.1, 277.8],
  [33, 375, 14, 289.4], [60, 367, 32.1, 296.8], [88, 367, 45.7, 297.2], [116, 380, 67.3, 286.4], [66, 434, 44.3, 251.7], [40, 432, 32.5, 257.6]];
type Warp = (x: number, y: number) => number[];
function tps(from: number[][], to: number[][], soft: number[]): (p: number[]) => number[] { // thin plate in any dimension
  const n = from.length, d = from[0].length, N = n + d + 1, k = d === 2 ? (r2: number) => (r2 > 1e-12 ? 0.5 * r2 * Math.log(r2) : 0) : (r2: number) => -Math.sqrt(r2), r2 = (a: number[], b: number[]) => a.reduce((s, v, i) => s + (v - b[i]) ** 2, 0);
  const A = Array.from({ length: N }, () => new Float64Array(N + to[0].length)); for (let i = 0; i < n; i++) { for (let j = 0; j < n; j++) A[i][j] = k(r2(from[i], from[j])); A[i][i] += soft[i] * (d === 2 ? 1 : -1) * (d === 2 ? 1 : 1); A[i][n] = A[n][i] = 1; for (let q = 0; q < d; q++) A[i][n + 1 + q] = A[n + 1 + q][i] = from[i][q]; to[i].forEach((v, q) => { A[i][N + q] = v; }); }
  for (let c = 0; c < N; c++) { let p = c; for (let r = c; r < N; r++) if (Math.abs(A[r][c]) > Math.abs(A[p][c])) p = r; [A[c], A[p]] = [A[p], A[c]]; for (let r = 0; r < N; r++) if (r !== c) { const f = A[r][c] / A[c][c]; if (f) for (let q = c; q < A[c].length; q++) A[r][q] -= f * A[c][q]; } }
  const W = to[0].map((_, q) => A.map((row, i) => row[N + q] / row[i])); return (p) => W.map((w) => { let s = w[n]; for (let q = 0; q < d; q++) s += w[n + 1 + q] * p[q]; for (let i = 0; i < n; i++) s += w[i] * k(r2(p, from[i])); return s; });
}
function align(dir: string): { warp: Warp; far: number[][] } {
  const op: number[][] = [], oq: number[][] = []; for (const l of readFileSync(dir + '/head.txt', 'utf8').split('\n')) if (l[0] === 'v') { const a = l.split(' ').slice(1).map(Number); if (a[4] <= 685.6) { op.push([a[2] * 1000, a[1] * 1000, a[0] * 1000]); oq.push([685.5 - a[4], a[3]]); } }
  const P = yasKonum(24), U = kafaKur().uv, hp: number[][] = [], hq: number[][] = []; for (let i = 0; i < P.length / 3; i++) if (U[2 * i] >= 0.4999 && U[2 * i + 1] > 0.2) { hp.push([P[3 * i] * 1000, P[3 * i + 1] * 1000, P[3 * i + 2] * 1000]); hq.push([U[2 * i] * 400 - 200, U[2 * i + 1] * 400]); }
  const near = (Q: number[][], x: number, y: number): number => { let b = 0, m = 1e9; Q.forEach((q, i) => { const e = (q[0] - x) ** 2 + (q[1] - y) ** 2; if (e < m) { m = e; b = i; } }); return b; };
  // 3d places of the landmarks, mirrored, so that the far parts of the heads can be laid over each other
  const a: number[][] = [], b: number[][] = []; for (const [x, y, u, v] of PAIRS) { const o = op[near(oq, x, y)], h = hp[near(hq, u, v)]; for (const s of x === 0 ? [1] : [1, -1]) { a.push([h[0] * s, h[1], h[2]]); b.push([(x === 0 ? 0 : o[0]) * s, o[1], o[2]]); } }
  const t3 = tps(a, b, a.map(() => 3)); const far: number[][] = []; const T = hp.map((p) => t3(p));
  for (let i = 0; i < oq.length; i++) { const [x, y] = oq[i], p = op[i]; if (y < 200 || y > 650 || x > 230 || PAIRS.some((q) => Math.hypot(q[0] - x, q[1] - y) < 26) || far.some((q) => Math.hypot(q[0] - x, q[1] - y) < 22)) continue; let m = 1e9, k = 0; for (let j = 0; j < T.length; j++) { const e = (T[j][0] - p[0]) ** 2 + (T[j][1] - p[1]) ** 2 + (T[j][2] - p[2]) ** 2; if (e < m) { m = e; k = j; } } if (m < 100) far.push([x, y, hq[k][0], hq[k][1], Math.sqrt(m)]); }
  const all = [...PAIRS.map((p) => [...p, 0.5]), ...far.map((p) => [p[0], p[1], p[2], p[3], 400])], sym = all.flatMap((p) => (p[0] < 1 ? [[0, p[1], 0, p[3], p[4]]] : [p, [-p[0], p[1], -p[2], p[3], p[4]]]));
  const t = tps(sym.map((p) => [p[0], p[1]]), sym.map((p) => [p[2], p[3]]), sym.map((p) => p[4])); return { warp: (x, y) => t([x, y]), far };
}

const kr = kirisikKur(ADAM, yuzKur(kafaKur(), ADAM));
// heights on his uv square, S pixels per mm
const S = 8, X0 = 95, Y0 = 135, W = 210 * S, H = 250 * S, DEEP = 1.7;
const ratio = new Map<string, number>(); for (const [x, y, , d0, , d1] of kr.ornek) ratio.set(`${x.toFixed(2)},${y.toFixed(2)}`, d0 / d1);
const profile = (x: number, w: number, p: number) => 0.78 * Math.exp(-(((Math.sqrt(x * x + 0.0036 * w * w) * 3) / w) ** p)) + 0.22 * Math.exp((-x * x) / (0.8 * w * w));
const lines = new Map<number, number[][]>(); for (const s of kr.parca) { const l = lines.get(s[8]); if (l) l.push(s); else lines.set(s[8], [s]); }
// not what is short, and not what is mostly a fold of his mesh: between the brows and next to the nose
for (const [id, l] of lines) { const len = l.reduce((t, a) => t + Math.hypot(a[2] - a[0], a[3] - a[1]), 0), x = l.reduce((t, a) => t + Math.abs(a[0] - 200), 0) / l.length, y = l.reduce((t, a) => t + a[1], 0) / l.length; const lip = y > 176 && y < 204 && x < 32; if ((!lip && len < (y > 311 ? 20 : 9)) || (x < 17 && y > 294 && y < 311) || (x > 16 && x < 48 && y > 190 && y < 240) || (x > 24 && y > 282 && y < 312) || y < 176) lines.delete(id); }
function draw(resting: boolean): Float32Array {
  const left = new Float32Array(W * H).fill(1), rim = new Float32Array(W * H), near = new Float32Array(W * H), D = new Float32Array(W * H), E = new Float32Array(W * H), stamp = new Int32Array(W * H).fill(-1); let id = 0;
  for (const parts of lines.values()) { id++; const seen: number[] = [], p = parts[0][7];
    for (const [ax, ay, bx, by, da, db, w] of parts) { const R = 3.2 * w, dx = bx - ax, dy = by - ay, L = dx * dx + dy * dy || 1e-9, q = resting ? (ratio.get(`${bx.toFixed(2)},${by.toFixed(2)}`) ?? 1) : 1;
      for (let y = Math.max(0, Math.floor((Math.min(ay, by) - R - Y0) * S)); y < Math.min(H, (Math.max(ay, by) + R - Y0) * S); y++) for (let x = Math.max(0, Math.floor((Math.min(ax, bx) - R - X0) * S)); x < Math.min(W, (Math.max(ax, bx) + R - X0) * S); x++) { const u = (x + 0.5) / S + X0 - ax, v = (y + 0.5) / S + Y0 - ay, t = Math.min(1, Math.max(0, (u * dx + v * dy) / L)), d = Math.hypot(u - t * dx, v - t * dy), i = y * W + x; if (d > R) continue; if (stamp[i] !== id) { stamp[i] = id; near[i] = 1e9; seen.push(i); } if (d < near[i]) { near[i] = d; D[i] = (da + (db - da) * t) * q; E[i] = w; } } }
    for (const i of seen) { left[i] *= 1 - Math.min(0.95, (D[i] * profile(near[i], E[i], p)) / DEEP); const z = (near[i] - 1.25 * E[i]) / (0.6 * E[i]); rim[i] += 0.12 * D[i] * Math.exp(-z * z); } }
  return left.map((v, i) => rim[i] - DEEP * (1 - v));
}
const full = draw(false), rest = draw(true);
const blur = (a: Float32Array, w: number, h: number, r: number): Float32Array => { for (let k = 0; k < 2; k++) for (const [n, m, s, t] of [[w, h, 1, w], [h, w, w, 1]]) { const o = new Float32Array(a.length); for (let j = 0; j < m; j++) { let q = 0; const at = (i: number) => a[j * t + Math.min(n - 1, Math.max(0, i)) * s]; for (let i = -r; i <= r; i++) q += at(i); for (let i = 0; i < n; i++) { o[j * t + i * s] = q / (2 * r + 1); q += at(i + r + 1) - at(i - r); } } a = o; } return a; };
// on our head: N texels over SIDE pixels of the layers, rows go across the face
const N = 1024, SIDE = 384, DOWN = 258, STEP = SIDE / N, { warp } = align(dir), G = 16, C = N / G + 1, U = new Float32Array(C * C), V = new Float32Array(C * C);
for (let j = 0; j < C; j++) for (let i = 0; i < C; i++) { const [u, v] = warp(SIDE / 2 - j * G * STEP, DOWN + i * G * STEP); U[j * C + i] = 200 + u; V[j * C + i] = v; }
const lerp4 = (a: Float32Array, w: number, h: number, x: number, y: number): number => { if (x < 0 || y < 0 || x >= w - 1 || y >= h - 1) return 0; const i = Math.floor(x), j = Math.floor(y), f = x - i, g = y - j, o = j * w + i; return (a[o] * (1 - f) + a[o + 1] * f) * (1 - g) + (a[o + w] * (1 - f) + a[o + w + 1] * f) * g; };
// skin rolls up between the lines: a wide valley around each
const soft = [full, rest].map((a) => { const near = blur(a, W, H, 2), wide = blur(a, W, H, 9), all = blur(a, W, H, 30); return a.map((_, i) => 0.6 * near[i] + 3.6 * wide[i] - 2 * all[i]); }), take = (a: Float32Array) => { const o = new Float32Array(N * N); for (let j = 0; j < N; j++) for (let i = 0; i < N; i++) { const x = (i + 0.5) / G, y = (j + 0.5) / G, e = Math.min(1, Math.min(i, j, N - 1 - i, N - 1 - j) / 24); o[j * N + i] = e * lerp4(a, W, H, (lerp4(U, C, C + 1, x, y) - X0) * S - 0.5, (lerp4(V, C, C + 1, x, y) - Y0) * S - 0.5); } return o; };
const h = take(soft[0]), r = take(soft[1]), hb = blur(h.map((v) => -Math.min(v, 0)), N, N, 4), rb = blur(r.map((v) => -Math.min(v, 0)), N, N, 4);
const slope = Buffer.alloc(N * N * 4, 255), depth = Buffer.alloc(N * N * 4, 255), b8 = (v: number) => Math.max(0, Math.min(255, Math.round(v))); let most = 0, cut = 0;
for (let j = 0; j < N; j++) for (let i = 0; i < N; i++) { const o = j * N + i, dx = i > 0 && i < N - 1 ? (h[o + 1] - h[o - 1]) / 2 / STEP : 0, dy = j > 0 && j < N - 1 ? (h[o + N] - h[o - N]) / 2 / STEP : 0; most = Math.max(most, Math.abs(dx), Math.abs(dy)); if (Math.max(Math.abs(dx), Math.abs(dy)) > 1) cut++; slope[4 * o] = b8(128 + 127 * dx); slope[4 * o + 1] = b8(128 + 127 * dy); slope[4 * o + 2] = 255; depth[4 * o] = b8(255 * Math.min(1, rb[o] / Math.max(hb[o], 1e-3)) ** 0.65); depth[4 * o + 1] = b8((-h[o] * 0.6 / 1.7) * 255); depth[4 * o + 2] = 0; }
console.log('steepest', most.toFixed(2), 'cut', cut, 'of', N * N); writeFileSync(dir + '/head_folds.rgba', slope); writeFileSync(dir + '/head_folds_depth.rgba', depth);
