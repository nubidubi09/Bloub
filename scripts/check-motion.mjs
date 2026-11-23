// Every animation clock in the app must stop or slow down for Reduce Motion (or when nothing moves):
// each TimelineView(.animation ...) needs "paused:" or "minimumInterval:".
import fs from 'node:fs'
const dir = new URL('../Assistant/', import.meta.url).pathname
const bad = []
for (const f of fs.readdirSync(dir).filter(f => f.endsWith('.swift'))) {
  fs.readFileSync(dir + f, 'utf8').split('\n').forEach((line, i) => {
    if (line.includes('TimelineView(.animation') && !/paused:|minimumInterval:/.test(line)) bad.push(`${f}:${i + 1}`)
  })
}
if (bad.length) { console.log('MOTION-FAIL never pauses:', bad.join(', ')); process.exit(1) }
console.log('MOTION-OK')
