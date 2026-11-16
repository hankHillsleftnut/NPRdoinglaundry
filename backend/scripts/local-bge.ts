/**
 * A small on-device embedder for measuring break detection without any API
 * (local-AI direction): BAAI/bge-small-en-v1.5 (BERT, 12 layers, 384 dims,
 * CLS pooling, normalised), read straight from its safetensors file and run in
 * plain TypeScript. Slow (about a second a sentence) and eval-only: it is not
 * shipped and is not on any request path.
 *
 *   BGE_DIR=<snapshot dir with model.safetensors and vocab.txt>
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

type T = { data: Float32Array; shape: number[] };

function loadSafetensors(file: string): Map<string, T> {
  const buf = readFileSync(file);
  const n = Number(buf.readBigUInt64LE(0));
  const header = JSON.parse(buf.subarray(8, 8 + n).toString('utf8')) as Record<string, { dtype: string; shape: number[]; data_offsets: [number, number] }>;
  const base = 8 + n;
  const out = new Map<string, T>();
  for (const [k, v] of Object.entries(header)) {
    if (k === '__metadata__' || v.dtype !== 'F32') continue;
    const [s, e] = v.data_offsets;
    const bytes = buf.subarray(base + s, base + e);
    const copy = new Float32Array(bytes.length / 4);
    for (let i = 0; i < copy.length; i += 1) copy[i] = bytes.readFloatLE(i * 4);
    out.set(k, { data: copy, shape: v.shape });
  }
  return out;
}

const isPunct = (ch: string) => /[\p{P}\p{S}]/u.test(ch);

export class LocalBge {
  private w: Map<string, T>;
  private vocab = new Map<string, number>();
  constructor(dir: string) {
    this.w = loadSafetensors(join(dir, 'model.safetensors'));
    readFileSync(join(dir, 'vocab.txt'), 'utf8').split('\n').forEach((t, i) => { if (t) this.vocab.set(t, i); });
  }

  tokenize(text: string): number[] {
    const clean = text.toLowerCase().normalize('NFD').replace(/\p{Mn}/gu, '');
    const words: string[] = [];
    for (const raw of clean.split(/\s+/u).filter(Boolean)) {
      let cur = '';
      for (const ch of raw) {
        if (isPunct(ch)) { if (cur) words.push(cur); words.push(ch); cur = ''; } else cur += ch;
      }
      if (cur) words.push(cur);
    }
    const ids = [this.vocab.get('[CLS]')!];
    for (const word of words) {
      let start = 0; const pieces: number[] = []; let bad = false;
      while (start < word.length) {
        let end = word.length; let found = -1;
        while (start < end) {
          const sub = (start > 0 ? '##' : '') + word.slice(start, end);
          const id = this.vocab.get(sub);
          if (id !== undefined) { found = id; break; }
          end -= 1;
        }
        if (found < 0) { bad = true; break; }
        pieces.push(found); start = end;
      }
      ids.push(...(bad ? [this.vocab.get('[UNK]')!] : pieces));
    }
    ids.push(this.vocab.get('[SEP]')!);
    return ids.slice(0, 512);
  }

  private t(name: string): Float32Array { const x = this.w.get(name); if (!x) throw new Error(`missing ${name}`); return x.data; }

  /** y[n, out] = x[n, in] · W[out, in]^T + b */
  private linear(x: Float32Array, n: number, inDim: number, W: Float32Array, b: Float32Array, outDim: number): Float32Array {
    const y = new Float32Array(n * outDim);
    for (let i = 0; i < n; i += 1) {
      const xo = i * inDim;
      for (let o = 0; o < outDim; o += 1) {
        let s = b[o]!; const wo = o * inDim;
        for (let k = 0; k < inDim; k += 1) s += x[xo + k]! * W[wo + k]!;
        y[i * outDim + o] = s;
      }
    }
    return y;
  }

  private layerNorm(x: Float32Array, n: number, d: number, g: Float32Array, b: Float32Array): void {
    for (let i = 0; i < n; i += 1) {
      let mean = 0; for (let k = 0; k < d; k += 1) mean += x[i * d + k]!; mean /= d;
      let v = 0; for (let k = 0; k < d; k += 1) { const z = x[i * d + k]! - mean; v += z * z; } v /= d;
      const inv = 1 / Math.sqrt(v + 1e-12);
      for (let k = 0; k < d; k += 1) x[i * d + k] = (x[i * d + k]! - mean) * inv * g[k]! + b[k]!;
    }
  }

  embed(text: string): number[] {
    const ids = this.tokenize(text); const n = ids.length; const d = 384; const H = 12; const hd = 32;
    const we = this.t('embeddings.word_embeddings.weight'), pe = this.t('embeddings.position_embeddings.weight'), te = this.t('embeddings.token_type_embeddings.weight');
    let x: Float32Array = new Float32Array(n * d);
    for (let i = 0; i < n; i += 1) for (let k = 0; k < d; k += 1) x[i * d + k] = we[ids[i]! * d + k]! + pe[i * d + k]! + te[k]!;
    this.layerNorm(x, n, d, this.t('embeddings.LayerNorm.weight'), this.t('embeddings.LayerNorm.bias'));
    for (let l = 0; l < 12; l += 1) {
      const p = `encoder.layer.${l}.`;
      const q = this.linear(x, n, d, this.t(`${p}attention.self.query.weight`), this.t(`${p}attention.self.query.bias`), d);
      const k = this.linear(x, n, d, this.t(`${p}attention.self.key.weight`), this.t(`${p}attention.self.key.bias`), d);
      const v = this.linear(x, n, d, this.t(`${p}attention.self.value.weight`), this.t(`${p}attention.self.value.bias`), d);
      const ctx = new Float32Array(n * d); const scale = 1 / Math.sqrt(hd); const sc = new Float32Array(n);
      for (let h = 0; h < H; h += 1) {
        for (let i = 0; i < n; i += 1) {
          let max = -Infinity;
          for (let j = 0; j < n; j += 1) {
            let s = 0; for (let e = 0; e < hd; e += 1) s += q[i * d + h * hd + e]! * k[j * d + h * hd + e]!;
            sc[j] = s * scale; if (sc[j]! > max) max = sc[j]!;
          }
          let sum = 0; for (let j = 0; j < n; j += 1) { sc[j] = Math.exp(sc[j]! - max); sum += sc[j]!; }
          for (let e = 0; e < hd; e += 1) { let s = 0; for (let j = 0; j < n; j += 1) s += sc[j]! * v[j * d + h * hd + e]!; ctx[i * d + h * hd + e] = s / sum; }
        }
      }
      const ao = this.linear(ctx, n, d, this.t(`${p}attention.output.dense.weight`), this.t(`${p}attention.output.dense.bias`), d);
      for (let i = 0; i < n * d; i += 1) ao[i] = ao[i]! + x[i]!;
      this.layerNorm(ao, n, d, this.t(`${p}attention.output.LayerNorm.weight`), this.t(`${p}attention.output.LayerNorm.bias`));
      const inter = this.linear(ao, n, d, this.t(`${p}intermediate.dense.weight`), this.t(`${p}intermediate.dense.bias`), 1536);
      for (let i = 0; i < inter.length; i += 1) { const z = inter[i]!; inter[i] = 0.5 * z * (1 + erf(z / Math.SQRT2)); }
      const out = this.linear(inter, n, 1536, this.t(`${p}output.dense.weight`), this.t(`${p}output.dense.bias`), d);
      for (let i = 0; i < n * d; i += 1) out[i] = out[i]! + ao[i]!;
      this.layerNorm(out, n, d, this.t(`${p}output.LayerNorm.weight`), this.t(`${p}output.LayerNorm.bias`));
      x = out;
    }
    const cls = Array.from(x.subarray(0, d));
    const norm = Math.sqrt(cls.reduce((s, z) => s + z * z, 0));
    return cls.map((z) => z / norm);
  }
}

/** Abramowitz-Stegun 7.1.26 (max error 1.5e-7): enough for GELU. */
function erf(x: number): number {
  const s = Math.sign(x); const a = Math.abs(x); const t = 1 / (1 + 0.3275911 * a);
  const y = 1 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496735) * t + 0.254829592) * t * Math.exp(-a * a);
  return s * y;
}
