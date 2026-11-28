/**
 * docTextExtractor — extracts plain text from legacy Word (.doc, Word 97-2003) files in the browser.
 * mammoth.js only reads .docx (a zip of XML); a .doc is a binary "compound file", read here directly.
 *
 * Usage:
 *   import { extractDocText, isZipFile } from 'c/docTextExtractor';
 *   if (isZipFile(arrayBuffer)) { ...it is really a .docx - use mammoth... }
 *   else { const text = extractDocText(arrayBuffer); }
 *
 * Also handles files that are named .doc but are really RTF or HTML (common for exported resumes).
 *
 * Binary .doc steps: open the compound file (FAT/MiniFAT/directory), read the "WordDocument" stream and
 * its table stream ("0Table"/"1Table"), then follow the piece table (CLX) to get the text in order.
 */

const ENDOFCHAIN = 0xfffffffe;
const MAX_SECTOR_ID = 0xfffffffa;

// Windows-1252 characters for bytes 0x80-0x9F (used by "compressed" 8-bit text pieces)
const CP1252 = {
    0x80: 0x20ac, 0x82: 0x201a, 0x83: 0x0192, 0x84: 0x201e, 0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021,
    0x88: 0x02c6, 0x89: 0x2030, 0x8a: 0x0160, 0x8b: 0x2039, 0x8c: 0x0152, 0x8e: 0x017d, 0x91: 0x2018,
    0x92: 0x2019, 0x93: 0x201c, 0x94: 0x201d, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02dc,
    0x99: 0x2122, 0x9a: 0x0161, 0x9b: 0x203a, 0x9c: 0x0153, 0x9e: 0x017e, 0x9f: 0x0178
};

export function isDocFile(fileName) {
    return /\.doc$/i.test(fileName || '');
}

/** True when the bytes are a zip (a .docx, even if it was named .doc). */
export function isZipFile(arrayBuffer) {
    const b = new Uint8Array(arrayBuffer, 0, Math.min(4, arrayBuffer.byteLength));
    return b.length >= 2 && b[0] === 0x50 && b[1] === 0x4b; // "PK"
}

/** Returns the document text. Throws an Error with a user-friendly message when it cannot be read. */
export function extractDocText(arrayBuffer) {
    const bytes = new Uint8Array(arrayBuffer);
    if (isCompoundFile(bytes)) return readWordBinary(bytes);

    const head = latin1(bytes.subarray(0, Math.min(bytes.length, 2048))).trimStart().toLowerCase();
    if (head.startsWith('{\\rtf')) return rtfToText(decodeText(bytes));
    if (head.startsWith('<') && /<html|<body|<!doctype|<\?xml/.test(head)) return htmlToText(decodeText(bytes));
    throw new Error('This file is not a Word document that can be read. Please save it as .docx or PDF.');
}

// ─── Compound file (OLE2) ──────────────────────────────────────────────────────────────

function isCompoundFile(b) {
    const sig = [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1];
    if (b.length < 512) return false;
    for (let i = 0; i < 8; i++) if (b[i] !== sig[i]) return false;
    return true;
}

function readCompoundFile(bytes) {
    const dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const sectorSize = 1 << dv.getUint16(0x1e, true);
    const miniSectorSize = 1 << dv.getUint16(0x20, true);
    const firstDirSector = dv.getUint32(0x30, true);
    const miniCutoff = dv.getUint32(0x38, true);
    const firstMiniFat = dv.getUint32(0x3c, true);
    let difatSector = dv.getUint32(0x44, true);
    const maxSectors = Math.floor(bytes.length / sectorSize);

    const sectorOffset = sid => (sid + 1) * sectorSize;

    // FAT sector list from the DIFAT (109 entries in the header, then chained DIFAT sectors)
    const fatSectors = [];
    for (let i = 0; i < 109; i++) {
        const sid = dv.getUint32(0x4c + i * 4, true);
        if (sid < MAX_SECTOR_ID) fatSectors.push(sid);
    }
    let guard = 0;
    while (difatSector < MAX_SECTOR_ID && guard++ < maxSectors) {
        const off = sectorOffset(difatSector);
        if (off + sectorSize > bytes.length) break;
        const perSector = sectorSize / 4 - 1;
        for (let i = 0; i < perSector; i++) {
            const sid = dv.getUint32(off + i * 4, true);
            if (sid < MAX_SECTOR_ID) fatSectors.push(sid);
        }
        difatSector = dv.getUint32(off + perSector * 4, true);
    }

    const fat = [];
    for (const sid of fatSectors) {
        const off = sectorOffset(sid);
        if (off + sectorSize > bytes.length) continue;
        for (let i = 0; i < sectorSize / 4; i++) fat.push(dv.getUint32(off + i * 4, true));
    }

    const chain = (start, table) => {
        const ids = [];
        const seen = new Set();
        let sid = start;
        while (sid < MAX_SECTOR_ID && sid < table.length && !seen.has(sid)) {
            seen.add(sid);
            ids.push(sid);
            sid = table[sid];
        }
        return ids;
    };

    const readChain = (start, size) => {
        const ids = chain(start, fat);
        const out = new Uint8Array(ids.length * sectorSize);
        ids.forEach((sid, i) => {
            const off = sectorOffset(sid);
            out.set(bytes.subarray(off, Math.min(off + sectorSize, bytes.length)), i * sectorSize);
        });
        return size == null ? out : out.subarray(0, Math.min(size, out.length));
    };

    // Directory entries
    const dirBytes = readChain(firstDirSector, null);
    const dirDv = new DataView(dirBytes.buffer, dirBytes.byteOffset, dirBytes.byteLength);
    const entries = [];
    for (let off = 0; off + 128 <= dirBytes.length; off += 128) {
        const nameLen = dirDv.getUint16(off + 64, true);
        const type = dirBytes[off + 66];
        if (type === 0 || nameLen < 2) continue;
        let name = '';
        for (let i = 0; i < nameLen / 2 - 1; i++) name += String.fromCharCode(dirDv.getUint16(off + i * 2, true));
        entries.push({
            name,
            type,
            start: dirDv.getUint32(off + 116, true),
            size: dirDv.getUint32(off + 120, true)
        });
    }
    const root = entries.find(e => e.type === 5);
    const miniStream = root ? readChain(root.start, root.size) : new Uint8Array(0);
    const miniFatBytes = firstMiniFat < MAX_SECTOR_ID ? readChain(firstMiniFat, null) : new Uint8Array(0);
    const miniFat = [];
    const mfDv = new DataView(miniFatBytes.buffer, miniFatBytes.byteOffset, miniFatBytes.byteLength);
    for (let i = 0; i + 4 <= miniFatBytes.length; i += 4) miniFat.push(mfDv.getUint32(i, true));

    return {
        stream(name) {
            const e = entries.find(x => x.type === 2 && x.name === name);
            if (!e) return null;
            if (e.size >= miniCutoff) return readChain(e.start, e.size);
            const ids = chain(e.start, miniFat);
            const out = new Uint8Array(ids.length * miniSectorSize);
            ids.forEach((sid, i) => {
                const off = sid * miniSectorSize;
                out.set(miniStream.subarray(off, Math.min(off + miniSectorSize, miniStream.length)), i * miniSectorSize);
            });
            return out.subarray(0, Math.min(e.size, out.length));
        }
    };
}

// ─── Word 97-2003 binary text ─────────────────────────────────────────────────────────

function readWordBinary(bytes) {
    const cf = readCompoundFile(bytes);
    const doc = cf.stream('WordDocument');
    if (!doc || doc.length < 0x200) {
        throw new Error('This .doc file has no Word text in it. Please save it as .docx or PDF.');
    }
    const dv = new DataView(doc.buffer, doc.byteOffset, doc.byteLength);
    if (dv.getUint16(0, true) !== 0xa5ec) {
        throw new Error('This .doc file is damaged or not a Word document. Please save it as .docx or PDF.');
    }
    const nFib = dv.getUint16(2, true);
    const flags = dv.getUint16(0x0a, true);
    if (flags & 0x0100) {
        throw new Error('This .doc file is password-protected. Please remove the password or save it as .docx or PDF.');
    }
    if (nFib < 0x00c0) {
        throw new Error('This .doc file was made with Word 95 or older, which is not supported. Please save it as .docx or PDF.');
    }
    const table = cf.stream((flags & 0x0200) ? '1Table' : '0Table');
    if (!table) throw new Error('This .doc file is damaged (no table stream). Please save it as .docx or PDF.');

    // FIB: FibBase (32 bytes) → csw + fibRgW → cslw + fibRgLw → cbRgFcLcb + fibRgFcLcb
    let pos = 32;
    const csw = dv.getUint16(pos, true);
    pos += 2 + csw * 2;
    const cslw = dv.getUint16(pos, true);
    const rgLw = pos + 2;
    pos = rgLw + cslw * 4;
    const rgFcLcb = pos + 2;
    const lw = i => dv.getInt32(rgLw + i * 4, true);
    const ccpText = lw(3), ccpFtn = lw(4), ccpHdd = lw(5), ccpAtn = lw(7), ccpEdn = lw(8), ccpTxbx = lw(9);
    const fcClx = dv.getUint32(rgFcLcb + 66 * 4, true);
    const lcbClx = dv.getUint32(rgFcLcb + 67 * 4, true);

    const all = readPieces(doc, table, fcClx, lcbClx);

    // Story order in the CP space: main, footnotes, headers, comments, endnotes, text boxes
    const mainEnd = ccpText;
    const hddStart = ccpText + ccpFtn;
    const txbxStart = hddStart + ccpHdd + ccpAtn + ccpEdn;
    const main = all.slice(0, mainEnd);
    const headers = ccpHdd > 0 ? all.slice(hddStart, hddStart + ccpHdd) : '';
    const boxes = ccpTxbx > 0 ? all.slice(txbxStart, txbxStart + ccpTxbx) : '';

    // Headers first: contact details often live in the page header
    return [headers, main, boxes].map(cleanWordText).filter(s => s.trim()).join('\n');
}

function readPieces(doc, table, fcClx, lcbClx) {
    const tdv = new DataView(table.buffer, table.byteOffset, table.byteLength);
    let pos = fcClx;
    const end = Math.min(fcClx + lcbClx, table.length);
    // Skip Prc blocks (formatting), stop at the Pcdt (piece table)
    while (pos < end && table[pos] === 0x01) {
        pos += 3 + tdv.getInt16(pos + 1, true);
    }
    if (pos >= end || table[pos] !== 0x02) {
        throw new Error('This .doc file is damaged (no piece table). Please save it as .docx or PDF.');
    }
    const lcb = tdv.getUint32(pos + 1, true);
    const plc = pos + 5;
    const n = Math.floor((lcb - 4) / 12);
    const parts = [];
    for (let i = 0; i < n; i++) {
        const cpStart = tdv.getUint32(plc + i * 4, true);
        const cpEnd = tdv.getUint32(plc + (i + 1) * 4, true);
        const pcd = plc + (n + 1) * 4 + i * 8;
        const fcRaw = tdv.getUint32(pcd + 2, true);
        const compressed = (fcRaw & 0x40000000) !== 0;
        const fc = fcRaw & 0x3fffffff;
        const count = Math.max(0, cpEnd - cpStart);
        let s = '';
        if (compressed) {
            const off = fc / 2;
            for (let k = 0; k < count && off + k < doc.length; k++) {
                const c = doc[off + k];
                s += String.fromCharCode(CP1252[c] || c);
            }
        } else {
            for (let k = 0; k < count && fc + k * 2 + 1 < doc.length; k++) {
                s += String.fromCharCode(doc[fc + k * 2] | (doc[fc + k * 2 + 1] << 8));
            }
        }
        parts.push(s);
    }
    return parts.join('');
}

/** Word control characters → plain text; keeps field results, drops field codes (e.g. HYPERLINK "..."). */
function cleanWordText(s) {
    let out = '';
    const fieldStack = []; // true while inside a field code (before the separator)
    for (let i = 0; i < s.length; i++) {
        const c = s.charCodeAt(i);
        if (c === 0x13) { fieldStack.push(true); continue; }          // field begin
        if (c === 0x14) { if (fieldStack.length) fieldStack[fieldStack.length - 1] = false; continue; } // separator
        if (c === 0x15) { fieldStack.pop(); continue; }               // field end
        if (fieldStack.some(inCode => inCode)) continue;
        if (c === 0x0d || c === 0x0b || c === 0x0c || c === 0x07) out += '\n'; // paragraph, line, page, cell
        else if (c === 0x09) out += '\t';
        else if (c === 0x1e) out += '-';                               // non-breaking hyphen
        else if (c === 0xa0) out += ' ';
        else if (c < 0x20 || c === 0x1f) continue;                     // pictures, footnote marks, soft hyphen
        else out += s[i];
    }
    return out.replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n');
}

// ─── RTF / HTML saved with a .doc name ─────────────────────────────────────────────────

const RTF_SKIP_GROUPS = /^(fonttbl|colortbl|stylesheet|info|pict|object|themedata|colorschememapping|latentstyles|datastore|xmlnstbl|listtable|listoverridetable|rsidtbl|generator|header|footer|headerl|headerr|headerf|footerl|footerr|footerf|fldinst|shppict|nonshppict|bkmkstart|bkmkend|filetbl|revtbl|mmathPr|wgrsptbl|pgdsctbl)$/;

function rtfToText(rtf) {
    let out = '';
    const stack = [];
    let skip = false;
    let ucSkip = 1;
    let i = 0;
    while (i < rtf.length) {
        const ch = rtf[i];
        if (ch === '{') { stack.push({ skip, ucSkip }); i++; continue; }
        if (ch === '}') { const st = stack.pop(); if (st) { skip = st.skip; ucSkip = st.ucSkip; } i++; continue; }
        if (ch === '\\') {
            const next = rtf[i + 1];
            if (next === '\\' || next === '{' || next === '}') { if (!skip) out += next; i += 2; continue; }
            if (next === '*') { skip = true; i += 2; continue; }
            if (next === "'") {
                const code = parseInt(rtf.substr(i + 2, 2), 16);
                if (!skip && !isNaN(code)) out += String.fromCharCode(CP1252[code] || code);
                i += 4;
                continue;
            }
            if (next === '~') { if (!skip) out += ' '; i += 2; continue; }
            if (next === '-' || next === '_') { if (!skip && next === '_') out += '-'; i += 2; continue; }
            const m = /^\\([a-zA-Z]+)(-?\d+)? ?/.exec(rtf.substr(i, 40));
            if (!m) { i += 2; continue; }
            const word = m[1];
            const arg = m[2] != null ? parseInt(m[2], 10) : null;
            i += m[0].length;
            if (RTF_SKIP_GROUPS.test(word)) { skip = true; continue; }
            if (skip) continue;
            if (word === 'par' || word === 'line' || word === 'row' || word === 'sect' || word === 'page') out += '\n';
            else if (word === 'cell') out += '\n';
            else if (word === 'tab') out += '\t';
            else if (word === 'bullet') out += '\u2022';
            else if (word === 'emdash') out += '\u2014';
            else if (word === 'endash') out += '\u2013';
            else if (word === 'lquote') out += '\u2018';
            else if (word === 'rquote') out += '\u2019';
            else if (word === 'ldblquote') out += '\u201c';
            else if (word === 'rdblquote') out += '\u201d';
            else if (word === 'uc' && arg != null) ucSkip = arg;
            else if (word === 'u' && arg != null) {
                out += String.fromCharCode(arg < 0 ? arg + 65536 : arg);
                // skip the ANSI fallback characters that follow \uN
                let k = 0;
                while (k < ucSkip && i < rtf.length) {
                    if (rtf[i] === '\\' && rtf[i + 1] === "'") i += 4; else i++;
                    k++;
                }
            }
            continue;
        }
        if (ch === '\r' || ch === '\n') { i++; continue; }
        if (!skip) out += ch;
        i++;
    }
    return out.replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
}

function htmlToText(html) {
    return html
        .replace(/<(script|style|xml)[^>]*>[\s\S]*?<\/\1>/gi, ' ')
        .replace(/<br\s*\/?>|<\/(p|div|li|h[1-6]|tr|td|th)>/gi, '\n')
        .replace(/<[^>]+>/g, ' ')
        .replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
        .replace(/&quot;/g, '"').replace(/&#(\d+);/g, (m, d) => String.fromCharCode(parseInt(d, 10)))
        .replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
}

// ─── Small helpers ──────────────────────────────────────────────────────────────────────

function latin1(b) {
    let s = '';
    for (let i = 0; i < b.length; i++) s += String.fromCharCode(b[i]);
    return s;
}

function decodeText(bytes) {
    try {
        return new TextDecoder('utf-8', { fatal: true }).decode(bytes);
    } catch (e) {
        return latin1(bytes);
    }
}
