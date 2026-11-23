// The main actions can be done from the keyboard.
import fs from 'node:fs'
const dir = new URL('../Assistant/', import.meta.url).pathname
const all = fs.readdirSync(dir).filter(f => f.endsWith('.swift')).map(f => fs.readFileSync(dir + f, 'utf8')).join('\n')
const need = { 'Chat ⌘1': /keyboardShortcut\([^)]*"1"/, 'Code ⌘2': /keyboardShortcut\([^)]*"2"/, 'sidebar ⌃⌘S': /keyboardShortcut\("s", modifiers: \[\.control, \.command\]\)/,
  'back ⌘[': /keyboardShortcut\("\["/, 'forward ⌘]': /keyboardShortcut\("\]"/, 'search ⌘F': /keyboardShortcut\("f"/, 'new chat ⌘N': /keyboardShortcut\("n"/ }
const missing = Object.entries(need).filter(([, re]) => !re.test(all)).map(([k]) => k)
if (missing.length) { console.log('SHORTCUTS-FAIL missing:', missing.join(', ')); process.exit(1) }
console.log('SHORTCUTS-OK')
