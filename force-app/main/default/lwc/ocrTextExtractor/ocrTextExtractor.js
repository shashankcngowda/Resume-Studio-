/**
 * ocrTextExtractor — reads text from resume images (PNG/JPG/WEBP/GIF/BMP) and scanned / image-only PDFs
 * with Tesseract OCR running locally in the browser (nothing leaves Salesforce).
 * Also exports extractResumeText(), the single helper the parsers use to turn any resume file into text.
 *
 * Usage:
 *   import { ocrImage, ocrPdf, isImageFile } from 'c/ocrTextExtractor';
 *   const text = await ocrImage(this, base64, msg => { this.status = msg; });
 *   const text = await ocrPdf(this, base64, msg => { ... });   // first MAX_OCR_PAGES pages
 *
 * Runs the Tesseract engine (WebAssembly) directly on the page: Lightning security blocks Web Workers,
 * so tesseract.js's worker wrapper is not used. English only (static resource tesseractEng).
 */
import { loadScript } from 'lightning/platformResourceLoader';
import tesseractCoreScript from '@salesforce/resourceUrl/tesseractCore';
import tesseractEngData from '@salesforce/resourceUrl/tesseractEng';
import { renderPdfPages, extractPdfText, isPdfFile } from 'c/pdfTextExtractor';
import { extractDocText, isDocFile, isZipFile } from 'c/docTextExtractor';

export const MAX_OCR_PAGES = 5;
const PAGE_TIMEOUT_MS = 90000;
// PDF pages are rendered at PDF_SCALE x 72 dpi; telling Tesseract the true dpi avoids dropped words
const PDF_SCALE = 2;

let enginePromise = null;

export function isImageFile(fileName, mimeType) {
    const name = (fileName || '').toLowerCase();
    const mime = (mimeType || '').toLowerCase();
    return /\.(png|jpe?g|webp|gif|bmp|tiff?)$/.test(name) || mime.startsWith('image/');
}

/** OCR of one image (base64 or bytes). */
export async function ocrImage(component, image, onProgress) {
    const bytes = typeof image === 'string' ? base64ToBytes(image) : image;
    report(onProgress, 'Loading OCR engine...');
    const engine = await getEngine(component);
    report(onProgress, 'Reading text from image (OCR)...');
    await yieldToBrowser();
    const prepared = await invertDarkAreas(bytes);
    return withTimeout(Promise.resolve().then(() => recognize(engine, prepared, 0)), PAGE_TIMEOUT_MS, 'Timed out reading the image');
}

/** OCR of a scanned / image-only PDF: renders up to MAX_OCR_PAGES pages and reads each one. */
export async function ocrPdf(component, base64, onProgress) {
    report(onProgress, 'Preparing scanned PDF for OCR...');
    const { images, totalPages } = await renderPdfPages(component, base64, MAX_OCR_PAGES, PDF_SCALE);
    report(onProgress, 'Loading OCR engine...');
    const engine = await getEngine(component);
    const texts = [];
    for (let i = 0; i < images.length; i++) {
        report(onProgress, 'Reading text from scanned PDF (OCR)... page ' + (i + 1) + ' of ' + images.length);
        await yieldToBrowser();
        const pageImage = await invertDarkAreas(images[i]);
        texts.push(await withTimeout(Promise.resolve().then(() => recognize(engine, pageImage, 72 * PDF_SCALE)),
            PAGE_TIMEOUT_MS, 'Timed out reading page ' + (i + 1)));
    }
    let text = texts.join('\n\n');
    if (totalPages > images.length) {
        console.warn('OCR read the first ' + images.length + ' of ' + totalPages + ' pages');
    }
    return text;
}

// Fewer than this many letters means a PDF has no real text layer (scanned / image-only)
const MIN_PDF_TEXT_LETTERS = 50;

/**
 * Extracts the plain text the standard parser needs, entirely in the browser:
 *   PDF  -> text layer (pdf.js), falling back to OCR for scanned / image-only PDFs
 *   image-> OCR
 *   .doc -> legacy Word / RTF / HTML reader (a .doc that is really a .docx is left to the server)
 * Returns null for formats Apex reads itself (DOCX, TXT, HTML).
 */
export async function extractResumeText(component, base64, fileName, mimeType, onProgress) {
    if (!base64) return null;
    if (isPdfFile(fileName, mimeType)) {
        const text = await extractPdfText(component, base64);
        if (text && text.replace(/[^A-Za-z]/g, '').length >= MIN_PDF_TEXT_LETTERS) return text;
        return ocrPdf(component, base64, onProgress);
    }
    if (isImageFile(fileName, mimeType)) {
        return ocrImage(component, base64, onProgress);
    }
    if (isDocFile(fileName)) {
        const buffer = base64ToBytes(base64).buffer;
        if (!isZipFile(buffer)) return extractDocText(buffer);
    }
    return null;
}

// ─── Engine ────────────────────────────────────────────────────────────────────────────

function getEngine(component) {
    if (!enginePromise) {
        enginePromise = initEngine(component).catch(err => {
            enginePromise = null; // allow a retry
            throw err;
        });
    }
    return enginePromise;
}

// Tiny WebAssembly module using a SIMD instruction (same check as the wasm-feature-detect library)
const SIMD_TEST = [0, 97, 115, 109, 1, 0, 0, 0, 1, 5, 1, 96, 0, 1, 123, 3, 2, 1, 0, 10, 10, 1, 8, 0, 65, 0, 253, 15, 253, 98, 11];

async function initEngine(component) {
    if (typeof WebAssembly === 'undefined' || !WebAssembly.validate(new Uint8Array(SIMD_TEST))) {
        throw new Error('This browser is too old for image reading (OCR). Please use a current version of Chrome, Edge, Firefox or Safari.');
    }
    const [, langBytes] = await Promise.all([
        loadScript(component, tesseractCoreScript),
        fetchLanguageData()
    ]);
    const factory = window.TesseractCore;
    if (typeof factory !== 'function') throw new Error('OCR engine failed to load');
    const core = await factory();
    core.FS.writeFile('eng.traineddata', langBytes);
    const api = new core.TessBaseAPI();
    if (api.Init(null, 'eng') === -1) throw new Error('OCR engine could not load the English language data');
    // Automatic page segmentation keeps resume blocks/columns apart better than single-block mode
    api.SetVariable('tessedit_pageseg_mode', '3');
    api.SetVariable('preserve_interword_spaces', '1');
    return { core, api };
}

async function fetchLanguageData() {
    const res = await fetch(tesseractEngData);
    if (!res.ok) throw new Error('Could not download OCR language data (' + res.status + ')');
    const buf = new Uint8Array(await res.arrayBuffer());
    // Stored gzip-compressed (the raw file is over the 5 MB static resource limit)
    if (buf[0] === 0x1f && buf[1] === 0x8b) {
        if (typeof DecompressionStream === 'undefined') {
            throw new Error('This browser cannot unpack the OCR language data');
        }
        const stream = new Blob([buf]).stream().pipeThrough(new DecompressionStream('gzip'));
        return new Uint8Array(await new Response(stream).arrayBuffer());
    }
    return buf;
}

/** dpi = 0 lets Tesseract use the image's own dpi or estimate it (uploaded images). */
function recognize(engine, bytes, dpi) {
    const { core, api } = engine;
    api.SetVariable('user_defined_dpi', String(dpi || 0));
    core.FS.writeFile('/input', bytes);
    try {
        if (api.SetImageFile(1, 0) === 1) throw new Error('This image format could not be read');
        const text = api.GetUTF8Text() || '';
        return cleanOcrText(text);
    } finally {
        try { api.Clear(); } catch (e) { /* ignore */ }
        try { core.FS.unlink('/input'); } catch (e) { /* ignore */ }
    }
}

/** Tidies OCR output: common bullet glyph misreads, stray symbols, extra blank lines. */
function cleanOcrText(text) {
    return text
        .replace(/\r/g, '')
        // Bullets are often read as + \u00ab \u00bb \u00a2 \u00a9 or the replacement character
        .replace(/^[ \t]*[\u2022\u00b7\u25cf\u25aa\u25a0\u2023\u25e6*+\u00ab\u00bb\u00a2\u00a9\ufffd][ \t]*(?=\S)/gm, '\u2022 ')
        .replace(/^[ \t]*[eo@][ \t]+(?=[A-Z])/gm, '\u2022 ')   // "e Managed..." / "o Led..." = misread bullets
        // Inline separators "Azure \u2022 CI/CD \u2022 SQL" misread the same way
        .replace(/[ \t]+[+\u00ab\u00bb\u00a2\u00b7\ufffd][ \t]+/g, ' \u2022 ')
        .replace(/[ \t]+[+\u00ab\u00bb\u00a2\u00b7\u2022\ufffd][ \t]*$/gm, '')
        // "nicole. williams88@gmail.com" \u2192 "nicole.williams88@gmail.com"
        .replace(/([A-Za-z0-9])\.[ \t]+(?=[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.)/g, '$1.')
        .replace(/[ \t]+$/gm, '')
        .replace(/\n{3,}/g, '\n\n')
        .trim();
}

// ─── Dark banners / sidebars ───────────────────────────────────────────────────────────

const TILE = 8;              // px per tile
const DARK_LUMA = 110;       // tile average below this = dark background
const MIN_AREA_TILES = 300;  // a dark region must be large (a banner or sidebar), not a bold letter
const MIN_SPAN_TILES = 20;
const CLOSE_RADIUS = 2;      // fills the holes light text leaves inside a dark region

/**
 * OCR reads dark text on a light background. Resume headers and sidebars often use light text on a dark
 * colour, which OCR mostly misses. Large dark regions are found and inverted (the rest of the page is only
 * turned to grey). Returns the original bytes when there is no dark region or anything fails.
 */
async function invertDarkAreas(bytes) {
    try {
        if (typeof createImageBitmap !== 'function' || typeof document === 'undefined') return bytes;
        const bitmap = await createImageBitmap(new Blob([bytes]));
        const w = bitmap.width, h = bitmap.height;
        const canvas = document.createElement('canvas');
        canvas.width = w;
        canvas.height = h;
        const ctx = canvas.getContext('2d', { willReadFrequently: true });
        ctx.drawImage(bitmap, 0, 0);
        if (typeof bitmap.close === 'function') bitmap.close();
        const img = ctx.getImageData(0, 0, w, h);
        const px = img.data;

        // 1. Average brightness per tile
        const tw = Math.ceil(w / TILE), th = Math.ceil(h / TILE);
        const sum = new Float64Array(tw * th), cnt = new Uint32Array(tw * th);
        const luma = new Uint8ClampedArray(w * h);
        for (let y = 0; y < h; y++) {
            const row = Math.floor(y / TILE) * tw;
            for (let x = 0; x < w; x++) {
                const p = (y * w + x) * 4;
                const l = (px[p] * 299 + px[p + 1] * 587 + px[p + 2] * 114) / 1000;
                luma[y * w + x] = l;
                const t = row + Math.floor(x / TILE);
                sum[t] += l;
                cnt[t]++;
            }
        }
        const dark = new Uint8Array(tw * th);
        for (let t = 0; t < dark.length; t++) dark[t] = sum[t] / cnt[t] < DARK_LUMA ? 1 : 0;

        // 2. Keep only large connected dark regions
        const keep = new Uint8Array(tw * th);
        const seen = new Uint8Array(tw * th);
        let found = false;
        for (let s = 0; s < dark.length; s++) {
            if (!dark[s] || seen[s]) continue;
            const region = [s];
            seen[s] = 1;
            let minX = tw, maxX = 0, minY = th, maxY = 0;
            for (let q = 0; q < region.length; q++) {
                const t = region[q], tx = t % tw, ty = (t - tx) / tw;
                if (tx < minX) minX = tx;
                if (tx > maxX) maxX = tx;
                if (ty < minY) minY = ty;
                if (ty > maxY) maxY = ty;
                const next = [tx > 0 ? t - 1 : -1, tx < tw - 1 ? t + 1 : -1, ty > 0 ? t - tw : -1, ty < th - 1 ? t + tw : -1];
                for (const n of next) {
                    if (n >= 0 && dark[n] && !seen[n]) { seen[n] = 1; region.push(n); }
                }
            }
            const spanX = maxX - minX + 1, spanY = maxY - minY + 1;
            if (region.length >= MIN_AREA_TILES && Math.max(spanX, spanY) >= MIN_SPAN_TILES && Math.min(spanX, spanY) >= 4) {
                for (const t of region) keep[t] = 1;
                found = true;
            }
        }
        if (!found) return bytes;

        // 3. Close the region (dilate then erode) so light letters inside it are inverted too
        const closed = erode(dilate(keep, tw, th, CLOSE_RADIUS), tw, th, CLOSE_RADIUS);
        fillEnclosedHoles(closed, tw, th);

        // 4. Background level of the inverted area (75th percentile), so it can be stretched to white:
        //    a grey box is taken for a picture and skipped by OCR, white is read as text
        const hist = new Uint32Array(256);
        let total = 0;
        for (let y = 0; y < h; y++) {
            const row = Math.floor(y / TILE) * tw;
            for (let x = 0; x < w; x++) {
                if (closed[row + Math.floor(x / TILE)]) { hist[255 - luma[y * w + x]]++; total++; }
            }
        }
        let bg = 255;
        for (let v = 0, acc = 0; v < 256; v++) {
            acc += hist[v];
            if (acc >= total * 0.75) { bg = Math.max(v, 1); break; }
        }
        const stretch = 255 / bg;

        // 5. Grey page, inverted (and stretched to a white background) inside dark regions
        for (let y = 0; y < h; y++) {
            const row = Math.floor(y / TILE) * tw;
            for (let x = 0; x < w; x++) {
                const i = y * w + x;
                const v = closed[row + Math.floor(x / TILE)] ? Math.min(255, (255 - luma[i]) * stretch) : luma[i];
                const p = i * 4;
                px[p] = v;
                px[p + 1] = v;
                px[p + 2] = v;
                px[p + 3] = 255;
            }
        }
        ctx.putImageData(img, 0, 0);
        const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/png'));
        if (!blob) return bytes;
        return new Uint8Array(await blob.arrayBuffer());
    } catch (e) {
        console.warn('OCR pre-processing skipped: ' + (e && e.message));
        return bytes;
    }
}

/**
 * Large light letters inside a banner (e.g. a wide "E") leave holes the closing step cannot fill.
 * Areas not reachable from the page edge are enclosed by the dark region and are added to it,
 * unless they are larger than half the region (a dark frame around the whole page).
 */
function fillEnclosedHoles(mask, tw, th) {
    const reach = new Uint8Array(mask.length);
    const queue = [];
    for (let ty = 0; ty < th; ty++) {
        for (let tx = 0; tx < tw; tx++) {
            const t = ty * tw + tx;
            if ((ty === 0 || ty === th - 1 || tx === 0 || tx === tw - 1) && !mask[t]) { reach[t] = 1; queue.push(t); }
        }
    }
    for (let q = 0; q < queue.length; q++) {
        const t = queue[q], tx = t % tw, ty = (t - tx) / tw;
        const next = [tx > 0 ? t - 1 : -1, tx < tw - 1 ? t + 1 : -1, ty > 0 ? t - tw : -1, ty < th - 1 ? t + tw : -1];
        for (const n of next) {
            if (n >= 0 && !mask[n] && !reach[n]) { reach[n] = 1; queue.push(n); }
        }
    }
    let holes = 0, set = 0;
    for (let t = 0; t < mask.length; t++) {
        if (mask[t]) set++;
        else if (!reach[t]) holes++;
    }
    if (holes === 0 || holes >= set * 0.5) return;
    for (let t = 0; t < mask.length; t++) {
        if (!mask[t] && !reach[t]) mask[t] = 1;
    }
}

function dilate(mask, tw, th, r) {
    const out = new Uint8Array(mask.length);
    for (let ty = 0; ty < th; ty++) {
        for (let tx = 0; tx < tw; tx++) {
            if (!mask[ty * tw + tx]) continue;
            for (let dy = -r; dy <= r; dy++) {
                for (let dx = -r; dx <= r; dx++) {
                    const x = tx + dx, y = ty + dy;
                    if (x >= 0 && x < tw && y >= 0 && y < th) out[y * tw + x] = 1;
                }
            }
        }
    }
    return out;
}

function erode(mask, tw, th, r) {
    const out = new Uint8Array(mask.length);
    for (let ty = 0; ty < th; ty++) {
        for (let tx = 0; tx < tw; tx++) {
            let all = 1;
            for (let dy = -r; dy <= r && all; dy++) {
                for (let dx = -r; dx <= r; dx++) {
                    const x = tx + dx, y = ty + dy;
                    // outside the page counts as "set" so regions touching the edge are not shrunk
                    if (x >= 0 && x < tw && y >= 0 && y < th && !mask[y * tw + x]) { all = 0; break; }
                }
            }
            out[ty * tw + tx] = all;
        }
    }
    return out;
}

// ─── Helpers ───────────────────────────────────────────────────────────────────────────

function report(onProgress, msg) {
    if (typeof onProgress === 'function') {
        try { onProgress(msg); } catch (e) { /* ignore */ }
    }
}

// OCR blocks the page while it runs; give the browser a moment to paint the progress message first
function yieldToBrowser() {
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    return new Promise(resolve => setTimeout(resolve, 50));
}

function withTimeout(promise, ms, message) {
    let timer;
    const timeout = new Promise((resolve, reject) => {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        timer = setTimeout(() => reject(new Error(message)), ms);
    });
    return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
}

function base64ToBytes(base64) {
    const binary = atob(base64);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
}
