// Figma .fig 파일의 1024×1024 아이콘 프레임을 SVG로 변환한다. 한 번만 쓰는 변환 도구다.
//   node fig-to-svg.mjs <file.fig> <output-dir> [skip-frame...]
// zstd 압축 해제(zlib.zstdDecompressSync) 때문에 Node.js 23.8 이상이 필요하다.
//
// .fig는 zip이고, 그 안의 canvas.fig가 "fig-kiwi" 형식이다. 헤더 뒤에 길이가 붙은 chunk 두 개가 있다.
// 첫째는 deflate로 압축한 kiwi 스키마, 둘째는 zstd(또는 deflate)로 압축한 문서 데이터다.
// 빈 요소도 </path>로 닫는다. Claude Design artboard 규칙과 맞춰 캔버스와 SVG를 그대로 주고받기 위해서다.
// 이 파일이 쓰는 기능(단색 채우기, 프레임 클리핑, OUTLINE mask)만 옮기고, 그 밖의 것을 만나면 멈춘다.
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { execFileSync } from 'node:child_process';

const [figPath, outDir, ...skip] = process.argv.slice(2);
if (!figPath || !outDir) {
    console.error('Usage: node fig-to-svg.mjs <file.fig> <output-dir> [skip-frame...]');
    process.exit(2);
}

// zip에서 canvas.fig만 꺼낸다. 압축 방식이 store라 unzip -p로 충분하다.
const canvas = execFileSync('unzip', ['-p', figPath, 'canvas.fig'], { maxBuffer: 64 << 20 });
if (canvas.subarray(0, 8).toString() !== 'fig-kiwi') throw new Error('not a fig-kiwi file');

const chunks = [];
for (let offset = 12; offset < canvas.length;) {
    const size = canvas.readUInt32LE(offset);
    chunks.push(canvas.subarray(offset + 4, offset + 4 + size));
    offset += 4 + size;
}
const inflate = (chunk) => chunk[0] === 0x28 && chunk[1] === 0xb5 && chunk[2] === 0x2f && chunk[3] === 0xfd
    ? zlib.zstdDecompressSync(chunk) : zlib.inflateRawSync(chunk);
const [schemaBytes, dataBytes] = chunks.map(inflate);

// kiwi 바이너리 읽기. varint, zigzag int, kiwi 고유의 float 인코딩, null로 끝나는 문자열을 쓴다.
class Reader {
    constructor(buffer) { this.buffer = buffer; this.offset = 0; }
    byte() { return this.buffer[this.offset++]; }
    uint() {
        let shift = 0, value = 0, b;
        do { b = this.byte(); value |= (b & 127) << shift; shift += 7; } while (b & 128 && shift < 35);
        return value >>> 0;
    }
    int() { const v = this.uint(); return v & 1 ? ~(v >>> 1) : v >>> 1; }
    uint64() {
        let shift = 0n, value = 0n, b;
        do { b = this.byte(); value |= BigInt(b & 127) << shift; shift += 7n; } while (b & 128);
        return value;
    }
    float() {
        const first = this.byte();
        if (first === 0) return 0;
        let bits = first | (this.byte() << 8) | (this.byte() << 16) | (this.byte() << 24);
        bits = (bits << 23) | (bits >>> 9);
        const view = new DataView(new ArrayBuffer(4));
        view.setInt32(0, bits, true);
        return view.getFloat32(0, true);
    }
    string() {
        const start = this.offset;
        while (this.buffer[this.offset] !== 0) this.offset++;
        return this.buffer.toString('utf8', start, this.offset++);
    }
}

// 스키마: 정의 목록. kind 0은 enum, 1은 struct, 2는 message다. 음수 type은 기본형이다.
const schemaReader = new Reader(schemaBytes);
const definitions = [];
for (let count = schemaReader.uint(); count--;) {
    const definition = { name: schemaReader.string(), kind: schemaReader.byte(), fields: [] };
    for (let fields = schemaReader.uint(); fields--;) {
        definition.fields.push({
            name: schemaReader.string(), type: schemaReader.int(),
            isArray: !!schemaReader.byte(), value: schemaReader.uint(),
        });
    }
    definitions.push(definition);
}
const primitives = {
    [-1]: (r) => !!r.byte(), [-2]: (r) => r.byte(), [-3]: (r) => r.int(), [-4]: (r) => r.uint(),
    [-5]: (r) => r.float(), [-6]: (r) => r.string(), [-7]: (r) => r.uint64(), [-8]: (r) => r.uint64(),
};
function decode(reader, type) {
    if (type < 0) return primitives[type](reader);
    const definition = definitions[type];
    if (definition.kind === 0) {
        const value = reader.uint();
        return definition.fields.find((f) => f.value === value)?.name ?? value;
    }
    const result = {};
    if (definition.kind === 1) {
        for (const field of definition.fields) result[field.name] = decodeField(reader, field);
        return result;
    }
    const byId = new Map(definition.fields.map((f) => [f.value, f]));
    for (;;) {
        const id = reader.uint();
        if (id === 0) return result;
        const field = byId.get(id);
        if (!field) throw new Error(`unknown field ${id} in ${definition.name}`);
        result[field.name] = decodeField(reader, field);
    }
}
function decodeField(reader, field) {
    if (!field.isArray) return decode(reader, field.type);
    const length = reader.uint();
    // byte 배열(blob)은 Buffer로 그대로 잘라 둔다.
    if (field.type === -2) {
        const bytes = reader.buffer.subarray(reader.offset, reader.offset + length);
        reader.offset += length;
        return bytes;
    }
    return Array.from({ length }, () => decode(reader, field.type));
}
const message = decode(new Reader(dataBytes), definitions.findIndex((d) => d.name === 'Message'));
const blobs = message.blobs.map((blob) => blob.bytes);
const nodes = message.nodeChanges;

// 트리 만들기. 형제는 position 문자열 순서가 아래(먼저 그림)에서 위다.
const key = (guid) => `${guid.sessionID}:${guid.localID}`;
const children = new Map();
for (const node of nodes) {
    if (!node.parentIndex) continue;
    const parent = key(node.parentIndex.guid);
    if (!children.has(parent)) children.set(parent, []);
    children.get(parent).push(node);
}
for (const list of children.values()) {
    list.sort((a, b) => (a.parentIndex.position < b.parentIndex.position ? -1 : 1));
}
const childrenOf = (node) => children.get(key(node.guid)) ?? [];

// 2×3 affine 행렬. Figma의 transform은 부모 좌표계 기준이다.
const multiply = (a, b) => ({
    m00: a.m00 * b.m00 + a.m01 * b.m10, m01: a.m00 * b.m01 + a.m01 * b.m11,
    m02: a.m00 * b.m02 + a.m01 * b.m12 + a.m02,
    m10: a.m10 * b.m00 + a.m11 * b.m10, m11: a.m10 * b.m01 + a.m11 * b.m11,
    m12: a.m10 * b.m02 + a.m11 * b.m12 + a.m12,
});
const identity = { m00: 1, m01: 0, m02: 0, m10: 0, m11: 1, m12: 0 };
const number = (v) => {
    const rounded = Math.round(v * 100) / 100;
    return Object.is(rounded, -0) ? '0' : String(rounded);
};
const point = (m, x, y) => `${number(m.m00 * x + m.m01 * y + m.m02)} ${number(m.m10 * x + m.m11 * y + m.m12)}`;

// 경로 blob: 명령 바이트 뒤에 float32 좌표가 온다. 0 닫기, 1 이동, 2 직선, 3 2차 곡선, 4 3차 곡선.
// 좌표를 프레임 좌표계로 미리 변환해 SVG에 transform을 남기지 않는다.
function pathData(blob, matrix) {
    const parts = [];
    for (let offset = 0; offset < blob.length;) {
        const command = blob[offset++];
        const read = (count) => {
            const values = [];
            for (let i = 0; i < count; i++, offset += 4) values.push(blob.readFloatLE(offset));
            return values;
        };
        const points = (values) => {
            const out = [];
            for (let i = 0; i < values.length; i += 2) out.push(point(matrix, values[i], values[i + 1]));
            return out.join(' ');
        };
        if (command === 0) parts.push('Z');
        else if (command === 1) parts.push(`M${points(read(2))}`);
        else if (command === 2) parts.push(`L${points(read(2))}`);
        else if (command === 3) parts.push(`Q${points(read(4))}`);
        else if (command === 4) parts.push(`C${points(read(6))}`);
        else throw new Error(`unknown path command ${command}`);
    }
    return parts.join('');
}

const hex = (c) => '#' + [c.r, c.g, c.b].map((v) => Math.round(v * 255).toString(16).padStart(2, '0')).join('');
const visiblePaints = (node) => (node.fillPaints ?? []).filter((p) => p.visible !== false && (p.opacity ?? 1) > 0);

function checkSupported(node) {
    if ((node.strokePaints ?? []).some((p) => p.visible !== false && (p.opacity ?? 1) > 0)) {
        throw new Error(`${node.name}: strokes are not supported`);
    }
    if ((node.effects ?? []).length) throw new Error(`${node.name}: effects are not supported`);
    if ((node.opacity ?? 1) !== 1) throw new Error(`${node.name}: layer opacity is not supported`);
    for (const paint of visiblePaints(node)) {
        if (paint.type !== 'SOLID') throw new Error(`${node.name}: ${paint.type} paint is not supported`);
    }
    for (const geometry of node.fillGeometry ?? []) {
        if (geometry.styleID) throw new Error(`${node.name}: per-region styles are not supported`);
    }
}

// 노드 하나의 채우기 경로들. 프레임과 사각형처럼 fillGeometry가 없는 노드는 크기로 사각형을 만든다.
function shapes(node, matrix) {
    const geometries = node.fillGeometry?.map((g) => ({
        d: pathData(blobs[g.commandsBlob], matrix), rule: g.windingRule === 'ODD' ? 'evenodd' : 'nonzero',
    })) ?? [{ d: rectangle(node, matrix), rule: 'nonzero' }];
    return geometries;
}
const rectangle = (node, m) =>
    `M${point(m, 0, 0)}L${point(m, node.size.x, 0)}L${point(m, node.size.x, node.size.y)}L${point(m, 0, node.size.y)}Z`;

let clipCount = 0;
// 마스크와 클리핑 정의를 모아 <defs>에 넣는다.
function render(node, matrix, defs, depth) {
    if (node.visible === false) return [];
    checkSupported(node);
    const indent = '  '.repeat(depth);
    const out = [];
    for (const paint of visiblePaints(node)) {
        const opacity = (paint.opacity ?? 1) * (paint.color.a ?? 1);
        for (const shape of shapes(node, matrix)) {
            out.push(`${indent}<path d="${shape.d}" fill="${hex(paint.color)}"`
                + (shape.rule === 'evenodd' ? ' fill-rule="evenodd"' : '')
                + (opacity < 1 ? ` fill-opacity="${number(opacity)}"` : '') + '></path>');
        }
    }
    let body = [];
    let maskId = null;
    for (const child of childrenOf(node)) {
        const childMatrix = multiply(matrix, child.transform);
        if (child.mask) {
            // OUTLINE mask는 마스크 레이어의 모양으로 위쪽 형제들을 자른다. 칠한 색은 쓰지 않는다.
            if (child.maskType !== 'OUTLINE') throw new Error(`${child.name}: ${child.maskType} mask is not supported`);
            maskId = `clip${++clipCount}`;
            defs.push(`    <clipPath id="${maskId}">`);
            for (const outline of outlines(child, childMatrix)) defs.push(`      <path d="${outline}"></path>`);
            defs.push('    </clipPath>');
            body.push({ clip: maskId, lines: [] });
            continue;
        }
        const lines = render(child, childMatrix, defs, depth + (maskId ? 2 : 1));
        if (maskId) body[body.length - 1].lines.push(...lines);
        else body.push({ lines });
    }
    // 프레임의 클리핑(frameMaskDisabled가 false)은 프레임 사각형으로 자른다.
    const clips = node.type === 'FRAME' && node.frameMaskDisabled === false && depth > 0;
    const content = [];
    for (const group of body) {
        if (group.clip) {
            content.push(`${indent}  <g clip-path="url(#${group.clip})">`, ...group.lines, `${indent}  </g>`);
        } else {
            content.push(...group.lines);
        }
    }
    if (clips && content.length) {
        const id = `clip${++clipCount}`;
        defs.push(`    <clipPath id="${id}">`, `      <path d="${rectangle(node, matrix)}"></path>`, '    </clipPath>');
        out.push(`${indent}<g clip-path="url(#${id})">`, ...content, `${indent}</g>`);
    } else {
        out.push(...content);
    }
    return out;
}

// 마스크 레이어와 그 자식의 채우기 모양. 칠의 투명도와 상관없이 모양만 쓴다.
function outlines(node, matrix) {
    if (node.visible === false) return [];
    const own = node.fillGeometry ? shapes(node, matrix).map((s) => s.d) : [];
    return [...own, ...childrenOf(node).flatMap((c) => outlines(c, multiply(matrix, c.transform)))];
}

const pages = nodes.filter((n) => n.type === 'CANVAS' && n.visible !== false);
fs.mkdirSync(outDir, { recursive: true });
for (const page of pages) {
    for (const frame of childrenOf(page)) {
        if (frame.type !== 'FRAME' || skip.includes(frame.name)) continue;
        if (frame.size.x !== 1024 || frame.size.y !== 1024) throw new Error(`${frame.name}: not 1024×1024`);
        clipCount = 0;
        const defs = [];
        // 최상위 프레임은 SVG 캔버스가 된다. 1024×1024 밖은 viewBox가 잘라 준다.
        const lines = render(frame, identity, defs, 0);
        const svg = [
            '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">',
            ...(defs.length ? ['  <defs>', ...defs, '  </defs>'] : []),
            ...lines,
            '</svg>',
            '',
        ].join('\n');
        fs.writeFileSync(path.join(outDir, `${frame.name}.svg`), svg);
        console.log(`${frame.name}.svg`);
    }
}
