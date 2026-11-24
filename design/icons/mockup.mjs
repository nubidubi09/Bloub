// Builds mockup.html: Bloub's code screen twice, once with the ink icons, once with Bloub soft. Run after build.mjs.
import { readFileSync, writeFileSync } from 'node:fs';

const icon = (style, name, size = 18, cls = '') =>
  readFileSync(`svg/${style}/${name}.svg`, 'utf8').trim()
    .replace(/ xmlns="[^"]+"/, '').replace('width="32" height="32"', `width="${size}" height="${size}" class="i ${cls}" aria-hidden="true"`);

function screen(style, label) {
  const I = (n, s, c) => icon(style, n, s, c), M = (n, s) => icon('moods', n, s);
  const row = (n, text, meta = '', ok = true) => `<div class="step">${I(n, 16)}<span>${text}</span><span class="meta">${meta}</span>${ok ? I('success', 15, 'ok') : ''}</div>`;
  return `<figure class="shot">
<figcaption>${label}</figcaption>
<div class="scroll"><div class="screen">
  <div class="menubar"><div class="notch">${M('thinking', 22)}<span>Thinking…</span></div></div>
  <div class="win">
    <aside class="side">
      <div class="lights"><i></i><i></i><i></i><span class="grow"></span>${I('sidebar', 17)}</div>
      <button class="nav">${I('chat-new', 17)}New chat</button>
      <button class="nav">${I('terminal', 17)}New session</button>
      <button class="nav">${I('search', 17)}Search</button>
      <div class="sec">${I('folder', 15)}Bloub</div>
      <button class="nav chat on">${I('code', 15)}Disable send while thinking</button>
      <button class="nav chat">${I('chat', 15)}Landing page copy</button>
      <button class="nav chat">${I('code', 15)}Refactor ChatStore<span class="grow"></span>${I('more', 15)}</button>
      <div class="sec">${I('folder', 15)}Voronda</div>
      <button class="nav chat">${I('chat', 15)}Visit checklist</button>
      <span class="grow"></span>
      <button class="nav">${I('settings', 17)}Settings</button>
    </aside>
    <main class="main">
      <header class="top">
        <span class="chip">${I('folder', 15)}~/Projects/Bloub${I('chevron-down', 12)}</span>
        <span class="seg"><b>${I('chat', 14)}Chat</b><b class="on">${I('code', 14)}Code</b></span>
        <span class="grow"></span>
        <span class="stat" title="Context">${I('context', 15)}42%</span>
        <span class="stat" title="Usage">${I('usage', 15)}18%</span>
        <span class="stat" title="Connectors">${I('connector', 15)}2</span>
      </header>
      <div class="feed">
        <div class="you">Make the send button disabled while Bloub is thinking</div>
        <div class="agent">
          <div class="who">${M('done', 22)}Bloub</div>
          ${row('file-code', 'Read', 'CodeView.swift')}
          ${row('edit', 'Edited', 'CodeView.swift <em class="add">+12</em> <em class="del">−3</em>')}
          ${row('terminal', 'Ran', 'swift build')}
          ${row('test', 'Ran 14 tests', 'all passed')}
          <div class="card">
            <div class="cardhead">${I('plan', 17)}Next: plan · 3 steps</div>
            <div class="todo">${I('task', 15)}Grey out the button while thinking</div>
            <div class="todo">${I('task', 15)}Show Bloub's squint in the composer</div>
            <div class="todo">${I('task', 15)}Add a UI test</div>
            <div class="acts"><button class="pri">${I('check', 14)}Approve plan</button><button>Cancel</button></div>
          </div>
          <div class="ask">${I('permissions', 17)}<span>Bloub wants to run <code>git commit</code></span><button>Allow</button><button>Don’t</button></div>
        </div>
      </div>
      <div class="composer">
        <div class="field">Ask Bloub to change something…</div>
        <div class="tools">${I('attach', 17)}${I('image', 17)}${I('voice', 17)}<span class="grow"></span>${I('branch', 15)}<span class="small">main</span><span class="send">${I('send', 16)}</span></div>
      </div>
    </main>
  </div>
</div></div>
</figure>`;
}

const html = `<meta charset="utf-8"><title>Bloub Icon Mockups</title>
<meta name="claude:viewport-fit-sides" content="cover">
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600&display=swap">
<style>
/* Layout: two identical Bloub screens stacked, only the icon style differs. The screens are deliberately dark (notch + macOS dark). */
:root{--bg:#f4f4f6;--fg:#141416;--muted:#6c6c74;
--win:#1c1c1f;--side:#161618;--line:#2c2c31;--txt:#ececf0;--sub:#9b9ba4;--tint:rgb(158,122,255);--ok:#5fd38a;--del:#ff7b7b;
--sans:Inter,-apple-system,system-ui,sans-serif}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#0d0d0f;--fg:#f2f2f4;--muted:#8e8e96;color-scheme:dark}}
:root[data-theme="dark"]{--bg:#0d0d0f;--fg:#f2f2f4;--muted:#8e8e96;color-scheme:dark}
body{background:var(--bg);color:var(--fg);font-family:var(--sans);padding-block:32px 56px;padding-left:max(16px,env(safe-area-inset-left,0px));padding-right:max(16px,env(safe-area-inset-right,0px))}
.wrap{max-width:1040px;margin:0 auto;display:flex;flex-direction:column;gap:40px}
h1{font-size:24px;font-weight:500;margin:0 0 4px}
.lead{margin:0;color:var(--muted);font-size:14px}
.shot{margin:0;display:flex;flex-direction:column;gap:10px}
figcaption{font-size:14px;font-weight:500}
.scroll{overflow-x:auto}
.screen{width:1000px;border-radius:14px;overflow:hidden;background:#0a0a0b;color:var(--txt);font-size:13px;border:1px solid #2a2a2e}
.i{flex:none;color:var(--sub)}
.menubar{height:34px;background:#000;display:flex;justify-content:center}
.notch{background:#000;color:#fff;display:flex;align-items:center;gap:8px;padding:0 18px 4px;border-radius:0 0 16px 16px;font-size:12px;color:#d8d8de}
.notch .i{color:#fff}
.win{display:grid;grid-template-columns:232px 1fr;height:600px;background:var(--win)}
.side{background:var(--side);border-right:1px solid var(--line);display:flex;flex-direction:column;gap:2px;padding:12px 10px}
.lights{display:flex;align-items:center;gap:7px;padding:2px 6px 12px}
.lights i{width:11px;height:11px;border-radius:50%;background:#ff5f57}.lights i+i{background:#febc2e}.lights i+i+i{background:#28c840}
.grow{flex:1}
button{font:inherit;color:inherit;background:none;border:0;cursor:default}
.nav{display:flex;align-items:center;gap:9px;padding:7px 8px;border-radius:8px;text-align:left;color:var(--txt);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.nav.chat{color:#c9c9d0;font-size:12.5px;padding:6px 8px 6px 14px}
.nav.on{background:rgba(158,122,255,.18);color:#fff}.nav.on .i{color:var(--tint)}
.sec{display:flex;align-items:center;gap:7px;font-size:11.5px;color:var(--sub);padding:14px 8px 4px;font-weight:500}
.main{display:flex;flex-direction:column;min-width:0}
.top{display:flex;align-items:center;gap:10px;padding:10px 16px;border-bottom:1px solid var(--line)}
.chip{display:flex;align-items:center;gap:7px;background:#26262b;border-radius:8px;padding:5px 9px;font-size:12.5px}
.seg{display:flex;background:#26262b;border-radius:8px;padding:2px;margin-left:8px}
.seg b{display:flex;align-items:center;gap:6px;font-weight:500;font-size:12px;padding:4px 10px;border-radius:6px;color:var(--sub)}
.seg b.on{background:#3a3a41;color:#fff}.seg b.on .i{color:#fff}
.stat{display:flex;align-items:center;gap:5px;color:var(--sub);font-size:12px;font-variant-numeric:tabular-nums}
.feed{flex:1;overflow:hidden;padding:20px 28px;display:flex;flex-direction:column;gap:16px}
.you{align-self:flex-end;background:#2b2b31;border-radius:14px;padding:9px 13px;max-width:60%}
.agent{display:flex;flex-direction:column;gap:6px;max-width:640px}
.who{display:flex;align-items:center;gap:8px;font-weight:500;margin-bottom:4px}.who .i{color:#fff}
.step{display:flex;align-items:center;gap:9px;padding:5px 0;color:#d6d6dc}
.step .meta{color:var(--sub)}.step .ok{color:var(--ok);margin-left:2px}
em{font-style:normal;font-variant-numeric:tabular-nums}.add{color:var(--ok)}.del{color:var(--del)}
.card{margin-top:8px;border:1px solid var(--line);border-radius:12px;padding:12px 14px;display:flex;flex-direction:column;gap:7px;background:#202024}
.cardhead{display:flex;align-items:center;gap:8px;font-weight:500}.cardhead .i{color:var(--tint)}
.todo{display:flex;align-items:center;gap:8px;color:#cfcfd6}
.acts{display:flex;gap:8px;margin-top:6px}
.acts button,.ask button{border:1px solid #3a3a41;border-radius:8px;padding:5px 12px;display:flex;align-items:center;gap:6px}
.acts .pri{background:var(--tint);border-color:var(--tint);color:#fff;font-weight:500}.acts .pri .i{color:#fff}
.ask{display:flex;align-items:center;gap:9px;margin-top:6px;padding:10px 12px;border-radius:12px;background:rgba(158,122,255,.1);border:1px solid rgba(158,122,255,.3)}
.ask>span{flex:1}.ask .i{color:var(--tint)}
code{font-family:ui-monospace,Menlo,monospace;font-size:12px;background:#2b2b31;padding:1px 5px;border-radius:5px}
.composer{margin:0 24px 20px;border:1px solid #34343a;border-radius:16px;background:#232327;padding:12px 14px;display:flex;flex-direction:column;gap:12px}
.field{color:#7d7d86}
.tools{display:flex;align-items:center;gap:12px}.small{color:var(--sub);font-size:12px;margin-left:-6px}
.send{width:30px;height:30px;border-radius:50%;background:var(--tint);display:grid;place-items:center}.send .i{color:#fff}
</style>
<div class="wrap">
<header><h1>Bloub icon mockups</h1><p class="lead">The same code session in Bloub, drawn twice. Only the icons change.</p></header>
${screen('ink', 'Bloub ink')}
${screen('bloub', 'Bloub soft')}
</div>
`;
writeFileSync('mockup.html', html);
console.log('ok');
