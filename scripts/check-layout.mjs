// Self-test of the main window's layout. Runs the debug build with -layoutWindow or -layoutFull: the app opens its
// window (and goes full screen), saves a picture and its measurements to the temp folder, and quits.
// Usage: node scripts/check-layout.mjs window|full   (build first into .build-check)
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'

const mode = process.argv[2]
if (!['window', 'full', 'code', 'codenew', 'codefull', 'chat', 'settings', 'memory', 'sidebar'].includes(mode)) { console.log('usage: check-layout.mjs window|full|code|codenew|codefull|chat|settings|memory|sidebar [light]'); process.exit(2) }
const light = process.argv[3] === 'light'
// Opened like a double-click (not run from this shell), so macOS treats Bloub itself as the app recording the screen.
const app = new URL('../.build-check/Build/Products/Debug/Assistant.app', import.meta.url).pathname
const folder = execFileSync('getconf', ['DARWIN_USER_TEMP_DIR']).toString().trim() + 'bloub-layout/'
fs.rmSync(folder + mode + '.json', { force: true })
const flag = { window: '-layoutWindow', full: '-layoutFull', code: '-layoutCode', codenew: '-layoutCodeNew', codefull: '-layoutCodeFull', chat: '-layoutChat', settings: '-layoutSettings', memory: '-layoutMemory', sidebar: '-layoutSidebar' }[mode]
execFileSync('open', ['-W', '-n', app, '--args', flag, ...(light ? ['-light'] : [])], { timeout: 30000, stdio: 'ignore' })
const f = JSON.parse(fs.readFileSync(folder + mode + '.json', 'utf8'))
const problems = []
if (f.fullScreen !== (mode === 'full' || mode === 'codefull')) problems.push(`full screen is ${f.fullScreen}`)
// the content starts below the title bar (the band), so it must fill exactly the rest
if (Math.abs(f.layout - (f.window - f.band)) > 1) problems.push(`layout is ${f.layout} pt tall below a ${f.band} pt title bar in a ${f.window} pt window`)
if (!(f.row >= 28 && f.row <= 90)) problems.push(`row is ${f.row} pt tall`)
// the row must not cover the sidebar: the search field starts below the row's bottom edge
if (!(f.searchTop >= f.row - 1)) problems.push(`search field starts at ${f.searchTop} pt, inside the ${f.row} pt row`)
if (problems.length) { console.log('LAYOUT-FAIL', JSON.stringify(f), '|', problems.join('; ')); process.exit(1) }
console.log(`LAYOUT-OK ${mode}`, JSON.stringify(f), 'picture:', folder + mode + '.png')
