// 从用户指定的旧项目加载实际 @jsquash/webp；不会修改旧项目。
import { readFile, writeFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import { resolve } from 'node:path';
const [legacy, input, w, h, output, repeats = '3'] = process.argv.slice(2);
if (!legacy || !output) throw new Error('usage: node wasm-baseline.mjs LEGACY_PROJECT INPUT_RGBA W H OUTPUT REPEATS');
const root = resolve(legacy, 'node_modules/@jsquash/webp');
const { default: encode, init } = await import(pathToFileURL(resolve(root, 'encode.js')));
const wasm = await WebAssembly.compile(await readFile(resolve(root, 'codec/enc/webp_enc_simd.wasm')));
await init(wasm);
const pixels = new Uint8ClampedArray(await readFile(input));
const image = { data: pixels, width: Number(w), height: Number(h) };
if (pixels.length !== image.width * image.height * 4) throw new Error('invalid raster');
const options = { quality: 80, lossless: 0, method: 4, exact: 0, alpha_quality: 100, thread_level: 0 };
await writeFile(output, Buffer.from(await encode(image, options)));
const samples = [];
let result;
for (let i = 0; i < Number(repeats); i++) {
  const start = performance.now();
  result = await encode(image, options);
  await writeFile(output, Buffer.from(result));
  samples.push(performance.now() - start);
}
const pkg = JSON.parse(await readFile(resolve(root, 'package.json'), 'utf8'));
console.log(JSON.stringify({backend: 'legacy-jsquash-simd-node', version: pkg.version,
  width: image.width, height: image.height, samplesMilliseconds: samples,
  outputBytes: result.byteLength, peakRSSBytes: process.resourceUsage().maxRSS * 1024}, null, 2));
