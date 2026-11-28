/**
 * pdfTextExtractor — shared helper that extracts plain text from a text-based PDF in the browser.
 * Used by the rule-based (no-AI) resume parser, which needs text instead of the PDF file.
 *
 * Usage:
 *   import { extractPdfText, isPdfFile } from 'c/pdfTextExtractor';
 *   const text = await extractPdfText(this, base64);   // `this` = the calling LightningElement
 *
 * How it works under Lightning security: real Web Workers are blocked and pdf.js's built-in
 * fallback relies on structuredClone, which hangs. So the pdf.js worker code runs on the page
 * and talks to the main library through two in-memory message ports that copy every message.
 */
import { loadScript } from 'lightning/platformResourceLoader';
import pdfjsLegacyScript from '@salesforce/resourceUrl/pdfjsLegacy';
import pdfWorkerScript from '@salesforce/resourceUrl/pdfworker';

const TIMEOUT_MS = 45000;

let pdfLib = null;
let pdfWorkerLib = null;

export function isPdfFile(fileName, mimeType) {
    const name = (fileName || '').toLowerCase();
    const mime = (mimeType || '').toLowerCase();
    return name.endsWith('.pdf') || mime.includes('pdf');
}

export async function extractPdfText(component, base64) {
    let timer;
    const timeout = new Promise((resolve, reject) => {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        timer = setTimeout(() => reject(new Error('Timed out reading the PDF')), TIMEOUT_MS);
    });
    try {
        return await Promise.race([extract(component, base64), timeout]);
    } finally {
        clearTimeout(timer);
    }
}

async function loadPdfJs(component) {
    if (pdfLib && pdfWorkerLib) return;
    await loadScript(component, pdfWorkerScript);
    await loadScript(component, pdfjsLegacyScript);
    const lib = window.pdfjsLib || window['pdfjs-dist/build/pdf'];
    const workerLib = window.pdfjsWorker || window['pdfjs-dist/build/pdf.worker'];
    if (!lib || !lib.getDocument || !lib.PDFWorker) {
        throw new Error('PDF library failed to load');
    }
    if (!workerLib || !workerLib.WorkerMessageHandler) {
        throw new Error('PDF worker library failed to load');
    }
    if (lib.GlobalWorkerOptions) {
        lib.GlobalWorkerOptions.workerSrc = pdfWorkerScript;
    }
    pdfLib = lib;
    pdfWorkerLib = workerLib;
}

function base64ToBytes(base64) {
    const binary = atob(base64);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) {
        bytes[i] = binary.charCodeAt(i);
    }
    return bytes;
}

/** Opens the PDF, runs `work(pdf)`, and always cleans up the document and its in-memory worker. */
async function withPdf(component, base64, work, extraOptions) {
    await loadPdfJs(component);
    const { mainPort, workerPort } = createPortPair();
    pdfWorkerLib.WorkerMessageHandler.initializeFromPort(workerPort);
    const worker = pdfLib.PDFWorker.fromPort({ port: mainPort });

    let pdf;
    try {
        pdf = await pdfLib.getDocument({
            data: base64ToBytes(base64),
            worker,
            isEvalSupported: false,
            disableFontFace: true,
            useSystemFonts: false,
            ...(extraOptions || {})
        }).promise;
        return await work(pdf);
    } finally {
        try {
            if (pdf) await pdf.destroy();
            worker.destroy();
        } catch (e) {
            // ignore cleanup errors
        }
    }
}

async function extract(component, base64) {
    return withPdf(component, base64, async pdf => {
        const pages = [];
        for (let p = 1; p <= pdf.numPages; p++) {
            const page = await pdf.getPage(p);
            const content = await page.getTextContent();
            pages.push(itemsToText(content.items));
        }
        return pages.join('\n\n');
    });
}

/**
 * Renders the first `maxPages` pages to PNG bytes (for OCR of scanned / image-only PDFs).
 * Returns { images: Uint8Array[], totalPages }.
 */
export async function renderPdfPages(component, base64, maxPages, scale) {
    let timer;
    const timeout = new Promise((resolve, reject) => {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        timer = setTimeout(() => reject(new Error('Timed out rendering the PDF')), TIMEOUT_MS * 2);
    });
    try {
        return await Promise.race([withPdf(component, base64, async pdf => {
            const images = [];
            const count = Math.min(pdf.numPages, maxPages || 5);
            for (let p = 1; p <= count; p++) {
                const page = await pdf.getPage(p);
                const viewport = page.getViewport({ scale: scale || 2 });
                const canvas = document.createElement('canvas');
                canvas.width = Math.ceil(viewport.width);
                canvas.height = Math.ceil(viewport.height);
                const ctx = canvas.getContext('2d');
                ctx.fillStyle = '#ffffff';
                ctx.fillRect(0, 0, canvas.width, canvas.height);
                await page.render({ canvasContext: ctx, viewport }).promise;
                images.push(dataUrlToBytes(canvas.toDataURL('image/png')));
                canvas.width = 0;
                canvas.height = 0;
            }
            return { images, totalPages: pdf.numPages };
        }, { isOffscreenCanvasSupported: false }), timeout]);
    } finally {
        clearTimeout(timer);
    }
}

function dataUrlToBytes(dataUrl) {
    return base64ToBytes(dataUrl.substring(dataUrl.indexOf(',') + 1));
}

// Messages must be copied: pdf.js reuses/resets objects right after posting them (e.g. text chunks)
function cloneMsg(v) {
    if (v === null || typeof v !== 'object') return v;
    if (v instanceof ArrayBuffer) return v.slice(0);
    if (v instanceof DataView) return new DataView(v.buffer.slice(v.byteOffset, v.byteOffset + v.byteLength));
    if (ArrayBuffer.isView(v)) return v.slice();
    if (Array.isArray(v)) return v.map(cloneMsg);
    if (v instanceof Map) {
        const m = new Map();
        v.forEach((val, k) => m.set(k, cloneMsg(val)));
        return m;
    }
    if (v instanceof Set) {
        const s = new Set();
        v.forEach(val => s.add(cloneMsg(val)));
        return s;
    }
    const o = {};
    Object.keys(v).forEach(k => { o[k] = cloneMsg(v[k]); });
    return o;
}

// Two in-memory message ports linked to each other
function createPortPair() {
    const make = () => ({ listeners: new Set(), peer: null, port: null });
    const a = make();
    const b = make();
    a.peer = b;
    b.peer = a;
    const toPort = (side) => {
        side.port = {
            postMessage(raw) {
                const data = cloneMsg(raw);
                Promise.resolve().then(() => {
                    side.peer.listeners.forEach(listener => listener.call(side.peer.port, { data }));
                });
            },
            addEventListener(type, listener) {
                if (type === 'message') side.listeners.add(listener);
            },
            removeEventListener(type, listener) {
                side.listeners.delete(listener);
            },
            terminate() {
                side.listeners.clear();
            }
        };
        return side.port;
    };
    return { mainPort: toPort(a), workerPort: toPort(b) };
}

// Rebuilds reading-order lines from positioned PDF text items. Wide horizontal gaps become
// 3 spaces so columns (e.g. "Registered Nurse      Jan 2020 - Present") stay separable.
function itemsToText(items) {
    const rows = [];
    for (const it of items) {
        if (!it.str || !it.transform) continue;
        const x = it.transform[4];
        const y = it.transform[5];
        const h = Math.abs(it.transform[3]) || it.height || 10;
        let row = rows.find(r => Math.abs(r.y - y) <= Math.max(r.h, h) * 0.5);
        if (!row) {
            row = { y, h, parts: [] };
            rows.push(row);
        }
        row.parts.push({ x, w: it.width || 0, str: it.str });
    }
    rows.sort((a, b) => b.y - a.y);
    return rows.map(r => {
        r.parts.sort((a, b) => a.x - b.x);
        let line = '';
        let lastEnd = null;
        for (const part of r.parts) {
            if (lastEnd !== null) {
                const gap = part.x - lastEnd;
                if (gap > r.h * 1.5) {
                    line += '   ';
                } else if (gap > r.h * 0.15 && !line.endsWith(' ') && !part.str.startsWith(' ')) {
                    line += ' ';
                }
            }
            line += part.str;
            lastEnd = part.x + part.w;
        }
        return line.trim();
    }).filter(l => l).join('\n');
}
