import { cp, mkdir, readdir } from 'node:fs/promises';

const output = '.vercel-static';
await mkdir(output, { recursive: true });
const entries = await readdir('.', { withFileTypes: true });
for (const entry of entries) {
    if (entry.isFile() && /\.(html|webmanifest)$/.test(entry.name)) {
        await cp(entry.name, `${output}/${entry.name}`);
    }
}
await cp('assets', `${output}/assets`, { recursive: true });
await cp('attendance-phone-sw.js', `${output}/attendance-phone-sw.js`);
