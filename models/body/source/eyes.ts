// the iris and the veins of the eyes of makehuman people, without any color: lua/body/eyes.lua has that of each. They are those of
// https://github.com/EddizEge/nobody (MIT, (c) 2026 Ediz Ege Mercan)
//
// node eyes.ts <folder of nobody> <folder>
// EYES=<folder> luajit glw --3d --background --exit-on-error --no-audio lua addons/goluwa-assets/models/body/source/eyes.lua
// which writes textures/body/eye_iris.dds and eye_veins.dds
import { writeFileSync } from 'node:fs';

const root = process.argv[2], dir = process.argv[3], im = (p: string) => import(root + '/src/' + p);
const { irisKur } = await im('goz/iris.ts'), { damarKur } = await im('goz/damar.ts');
const b8 = (v: number) => Math.max(0, Math.min(255, Math.round(v))), linear = (v: number) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);

// x goes around it, y from the pupil to the edge. r is the root of how light it is, 1 for three times as light as on average, g how
// high it is from -0.15 to 0.2 mm, b what is left of the light in its pits, a its brown spots
const GREY = 0.3, neutral = { ana: [GREY, GREY, GREY], halka: [GREY, GREY, GREY], halkaPay: 0, halkaBas: 0, icKoyu: 0, dis: 0, disEn: 1, lif: 0.8, ton: [1, 1, 1], doygun: 1 };
const { renk, yukseklik } = irisKur(35, { iris: neutral }), { v: C, w: W, h: H } = renk[0], Y = yukseklik[0].v, iris = Buffer.alloc(W * H * 4);
let mean = 0;
for (let o = 0; o < W * H; o++) {
  const r = linear(C[4 * o] / 255), g = linear(C[4 * o + 1] / 255), b = linear(C[4 * o + 2] / 255), spot = Math.floor(o / W) / H > 0.12 ? Math.min(1, Math.max(0, ((r - b) / Math.max(r, 1e-3) - 0.35) / 0.4)) : 0;
  const light = g / GREY; mean += light / (W * H);
  iris[4 * o] = b8(255 * Math.sqrt(light / 3)); iris[4 * o + 1] = b8(255 * (Y[o] + 0.15) / 0.35); iris[4 * o + 2] = C[4 * o + 3]; iris[4 * o + 3] = b8(255 * spot);
}
console.log('iris', W, H, 'mean light', mean.toFixed(3)); writeFileSync(dir + '/eye_iris.rgba', iris);

// from the front, 18 mm along the ball to each side of the middle. r are sharp veins, g those a bit below, b those deep in it, a is what
// is yellow, most next to the nose on the left
const { keskin, yumusak } = damarKur(35, 1), sharp = keskin[1], soft = yumusak[0], N = sharp.w, veins = Buffer.alloc(N * N * 4);
for (let j = 0; j < N; j++) for (let i = 0; i < N; i++) {
  const o = 4 * (j * N + i), s = soft.w / N, x = Math.min(soft.w - 1.001, Math.max(0, (i + 0.5) * s - 0.5)), y = Math.min(soft.h - 1.001, Math.max(0, (j + 0.5) * s - 0.5)), a = Math.floor(x), b = Math.floor(y), u = x - a, v = y - b, at = (k: number) => { const q = 4 * (b * soft.w + a) + k, t = soft.v; return (t[q] * (1 - u) + t[q + 4] * u) * (1 - v) + (t[q + 4 * soft.w] * (1 - u) + t[q + 4 * soft.w + 4] * u) * v; };
  veins[o] = sharp.v[j * N + i]; for (let k = 0; k < 3; k++) veins[o + 1 + k] = b8(at(k));
}
console.log('veins', N, N); writeFileSync(dir + '/eye_veins.rgba', veins);
