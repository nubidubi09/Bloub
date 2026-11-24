// Readable text must not use the faint tertiary/quaternary grey (too little contrast, worst in light mode).
// Disabled controls may (WCAG exempts them): lines that mention "enabled" are allowed.
import fs from 'node:fs'
const dir = new URL('../Assistant/', import.meta.url).pathname
const files = ['MainWindow.swift', 'CodeView.swift', 'Sidebar.swift', 'Settings.swift', 'Overlays.swift', 'MemoryView.swift', 'ChatHome.swift', 'Markdown.swift', 'AttachmentViews.swift', 'WebViews.swift']
const bad = []
for (const f of files) fs.readFileSync(dir + f, 'utf8').split('\n').forEach((line, i) => {
  if (/foregroundStyle\(\.(tertiary|quaternary)|AnyShapeStyle\(\.(tertiary|quaternary)\)/.test(line) && !line.includes('enabled')) bad.push(`${f}:${i + 1}`)
})
if (bad.length) { console.log('FAINT-FAIL', bad.join(', ')); process.exit(1) }
console.log('FAINT-OK')
