#!/usr/bin/env python3
"""Clickable HTML sample of the diagnosis window's decision list (docs/list-pages.md step 4), from real readings.

    python3 scripts/diagnosis-sample.py <output.html> [--app /Applications/LiteGauge.app]

Reads `litegauge care reclaim --dry-run --json` (read-only: plans, closes nothing) and writes one self-contained page.
The output holds the names of the apps running on this Mac: write it outside this public repository.
Ticking, the action bar, the suggestion, undo and the keys all work in the page; nothing is sent back to the app.
"""
import argparse
import json
import subprocess
from pathlib import Path

PAGE = r"""<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>轻仪 · 资源建议列表样板</title>
<style>
:root{--bg:#f5f5f7;--card:#fff;--ink:#1d1d1f;--mute:#6e6e73;--line:#e5e5ea;--sel:#e8f0fe;
 --g1:#e9f1ff;--g1k:#1f5fbf;--g2:#e8f6ec;--g2k:#1e7b34;--g3:#f0f0f2;--g3k:#666;--warn:#b25e00}
@media (prefers-color-scheme:dark){:root{--bg:#1c1c1e;--card:#2a2a2d;--ink:#f2f2f7;--mute:#a1a1a6;--line:#3a3a3c;--sel:#203552;
 --g1:#1b2a44;--g1k:#8ab4ff;--g2:#183022;--g2k:#7ad68f;--g3:#2c2c2e;--g3k:#aaa;--warn:#ffb340}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:13px/1.45 -apple-system,"PingFang SC",sans-serif}
.wrap{display:grid;grid-template-columns:minmax(560px,760px) 1fr;gap:18px;padding:18px;max-width:1300px;margin:auto}
.win{background:var(--card);border:1px solid var(--line);border-radius:12px;overflow:hidden;box-shadow:0 8px 30px rgba(0,0,0,.08)}
.title{padding:9px 14px;border-bottom:1px solid var(--line);font-weight:600;text-align:center;color:var(--mute)}
.head{padding:14px 16px 6px}.head h1{font-size:18px;margin:0 0 4px}.sum{font-variant-numeric:tabular-nums;color:var(--mute)}
.suggest{margin:10px 16px;padding:10px 12px;border-radius:9px;background:var(--g1);display:flex;gap:10px;align-items:center}
.suggest b{color:var(--g1k)}.suggest .sp{flex:1}
button{font:inherit;border:1px solid var(--line);background:var(--card);color:var(--ink);border-radius:6px;padding:3px 10px;cursor:pointer}
button.pri{background:#0a84ff;color:#fff;border-color:#0a84ff}
.list{height:440px;overflow:auto;border-top:1px solid var(--line);outline:none}
.grp{display:flex;align-items:center;gap:8px;padding:6px 14px;font-weight:600;position:sticky;top:0;z-index:1}
.grp .n{font-weight:400;color:var(--mute)}.grp .fold{margin-left:auto;color:var(--mute);cursor:pointer;font-weight:400}
.row{display:grid;grid-template-columns:22px 1fr 90px 70px 120px;gap:8px;align-items:center;padding:5px 14px;border-bottom:1px solid var(--line);cursor:default}
.row.cur{outline:2px solid #0a84ff;outline-offset:-2px}.row.on{background:var(--sel)}
.row .m{text-align:right;font-variant-numeric:tabular-nums}.row .d{color:var(--mute);font-size:12px}
.row .act{opacity:0;justify-self:end}.row:hover .act,.row.cur .act{opacity:1}
.box{width:15px;height:15px;border:1.5px solid #8e8e93;border-radius:3px;display:inline-grid;place-items:center;font-size:11px;cursor:pointer;background:var(--card)}
.box.on{background:#0a84ff;border-color:#0a84ff;color:#fff}.box.part{background:#0a84ff;border-color:#0a84ff;color:#fff}
.box.lock{opacity:.35;cursor:not-allowed}
.g1{background:var(--g1)}.g1 .k{color:var(--g1k)}.g2{background:var(--g2)}.g2 .k{color:var(--g2k)}.g3{background:var(--g3)}.g3 .k{color:var(--g3k)}
.bar{display:none;gap:8px;align-items:center;padding:9px 14px;border-top:1px solid var(--line);background:var(--card)}
.bar.show{display:flex}.bar .sp{flex:1}
.toast{display:none;margin:0 14px 10px;padding:8px 12px;border-radius:8px;background:#1d1d1f;color:#fff;align-items:center;gap:10px}
.toast.show{display:flex}.toast button{background:transparent;color:#8ab4ff;border:0}
.keys{padding:6px 14px 10px;color:var(--mute);font-size:12px}
.bg{padding:8px 14px;color:var(--mute);border-top:1px solid var(--line)}
.side{font-size:13px}.side h2{font-size:15px;margin:4px 0 8px}.side .card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:12px 14px;margin-bottom:12px}
.side li{margin:3px 0}
.pv{position:fixed;inset:0;background:rgba(0,0,0,.35);display:none;place-items:center}.pv.show{display:grid}
.pv .c{background:var(--card);border-radius:14px;padding:22px 26px;min-width:380px;max-width:520px;box-shadow:0 20px 60px rgba(0,0,0,.3)}
.pv h3{font-size:22px;margin:0 0 6px}.pv .big{font-size:28px;font-weight:600;font-variant-numeric:tabular-nums}
</style></head><body>
<div class="wrap">
<div class="win" id="win">
 <div class="title">LiteGauge · 资源建议与自动处理</div>
 <div class="head"><h1>该关哪些，你勾；系统先挑好一批</h1><div class="sum" id="sum"></div></div>
 <div class="suggest" id="suggest"><span>系统建议：<b id="sgText"></b></span><span class="sp"></span>
   <button id="sgPeek">选中看看</button><button class="pri" id="sgDo">照办</button></div>
 <div class="list" id="list" tabindex="0"></div>
 <div class="bg" id="bg"></div>
 <div class="toast" id="toast"><span id="toastText"></span><span style="flex:1"></span><button id="undo">撤销 ⌘Z</button></div>
 <div class="bar" id="bar"><span id="picked"></span><span class="sp"></span>
   <button id="aProtect">加入保护</button><button id="aUnprotect">移出保护</button><button class="pri" id="aClose">正常关闭</button><button id="aCancel">取消 Esc</button></div>
 <div class="keys">↑↓ 移动　空格 预览　⌘↩ 关闭这一个　X 勾选　⇧点 连选　⌘A 全选　⌘Z 撤销　Esc 取消　⌘F 本页找</div>
</div>
<div class="side">
 <div class="card"><h2>这页的三问</h2><ol>
  <li><b>要你定什么</b>：关掉哪些应用省内存；哪些以后都别关（加入保护）。</li>
  <li><b>一次多少条</b>：本机此刻 __COUNTS__。</li>
  <li><b>一眼分清什么</b>：能关的 / 受保护的 / 系统的，各一种底色；底色只表示组，不表示好坏。</li></ol></div>
 <div class="card"><h2>怎么办</h2><ul>
  <li>系统先挑好「建议关闭」那一批：<b>照办</b>一下关完，或<b>选中看看</b>先勾上再改。</li>
  <li>行上直接办：鼠标移上去出「关闭」；⌘↩ 关当前这一个。</li>
  <li>勾几条，底部出动作条：正常关闭 / 加入保护 / 移出保护（只对你自己加的）。</li>
  <li>办完说办了几个、还剩几个，<b>能撤销</b>：关闭的撤销 = 重新打开（窗口和没存的内容回不来，提示里明说）；保护的撤销 = 改回去。</li>
  <li>关闭只发正常退出，有没存的会停在保存提示，不强制。终端、Claude、Codex 这些内置保护锁死，勾不上。</li>
  <li>原来那个「按建议处理」（关闭 + 清后台 + 回收）还在，就是「照办」。</li></ul></div>
 <div class="card"><h2>样板说明</h2><p>数据是 __WHEN__ 本机 <code>litegauge care reclaim --dry-run</code> 的真实读数；页面里点什么都不会真的关应用。</p></div>
</div></div>
<div class="pv" id="pv"><div class="c"><h3 id="pvName"></h3><div class="big" id="pvMem"></div><p id="pvWhy"></p><p class="d" id="pvMore" style="color:var(--mute)"></p><p style="color:var(--mute);font-size:12px">空格或 Esc 关闭</p></div></div>
<script>
const DATA=__DATA__;
const fmt=b=>b>=2**30?(b/2**30).toFixed(1)+' GiB':Math.round(b/2**20)+' MiB';
let rows=[],groups=[],picked=new Set(),cur=0,last=null,undoStack=[],folded={sys:true};
function build(){
 const can=DATA.apps.map(a=>({...a,g:'can'})), prot=DATA.protectedApps.filter(a=>a.reason!=='system').map(a=>({...a,g:'prot'})), sys=DATA.protectedApps.filter(a=>a.reason==='system').map(a=>({...a,g:'sys'}));
 groups=[{id:'can',name:'可以关',cls:'g1',items:can},{id:'prot',name:'受保护（不会关）',cls:'g2',items:prot},{id:'sys',name:'系统界面（不处理）',cls:'g3',items:sys}];
}
function lockedRow(r){return r.g==='sys'||(r.g==='prot'&&r.reason!=='user')}
function render(){
 const L=document.getElementById('list');L.innerHTML='';rows=[];
 for(const g of groups){
  const sel=g.items.filter(r=>picked.has(r.bundleID)).length, pickable=g.items.filter(r=>!lockedRow(r));
  const h=document.createElement('div');h.className='grp '+g.cls;
  const st=sel===0?'':sel===pickable.length?'on':'part';
  h.innerHTML=`<span class="box ${pickable.length?st:'lock'}" title="选这一整组">${st==='on'?'✓':st==='part'?'–':''}</span><span class="k">${g.name}</span><span class="n">${g.items.length} 个 · ${fmt(g.items.reduce((s,r)=>s+r.footprintBytes,0))}</span><span class="fold">${folded[g.id]?'展开':'收起'}</span>`;
  h.querySelector('.box').onclick=()=>{if(!pickable.length)return;const all=sel===pickable.length;pickable.forEach(r=>all?picked.delete(r.bundleID):picked.add(r.bundleID));render()};
  h.querySelector('.fold').onclick=()=>{folded[g.id]=!folded[g.id];render()};
  L.appendChild(h);
  if(folded[g.id])continue;
  for(const r of g.items){
   const i=rows.length;rows.push(r);
   const e=document.createElement('div');e.className='row'+(picked.has(r.bundleID)?' on':'')+(i===cur?' cur':'');
   const lk=lockedRow(r);
   e.innerHTML=`${lk?'<span></span>':`<span class="box ${picked.has(r.bundleID)?'on':''}">${picked.has(r.bundleID)?'✓':''}</span>`}<span>${r.name} <span class="d">${r.g==='can'?'':r.detail}</span></span><span class="m">${fmt(r.footprintBytes)}</span><span class="d">PID ${r.pid}</span>`+
    (r.g==='can'?'<button class="act">关闭</button>':r.reason==='user'?'<button class="act">移出保护</button>':'<span></span>');
   if(!lk)e.querySelector('.box').onclick=ev=>toggle(i,ev.shiftKey);
   e.onclick=ev=>{if(ev.target.closest('.box,button'))return;cur=i;render()};
   const b=e.querySelector('button.act');if(b)b.onclick=()=>r.g==='can'?act('close',[r]):act('unprotect',[r]);
   L.appendChild(e);
  }
 }
 const ps=[...picked].map(id=>rows.find(r=>r.bundleID===id)||find(id)).filter(Boolean);
 document.getElementById('bar').classList.toggle('show',ps.length>0);
 document.getElementById('picked').textContent=`已选 ${ps.length} 个 · ${fmt(ps.reduce((s,r)=>s+r.footprintBytes,0))}`;
 document.getElementById('aClose').style.display=ps.some(r=>r.g==='can')?'':'none';
 document.getElementById('aProtect').style.display=ps.some(r=>r.g==='can')?'':'none';
 document.getElementById('aUnprotect').style.display=ps.some(r=>r.g==='prot')?'':'none';
 const can=groups[0].items;
 document.getElementById('sum').textContent=`内存 ${fmt(DATA.beforeBytes)} 已用 · 压力${DATA.before.pressure} · 可以关 ${can.length} 个，合计 ${fmt(can.reduce((s,r)=>s+r.footprintBytes,0))}`;
 document.getElementById('sgText').textContent=can.length?`关闭 ${can.length} 个能关的应用，约省 ${fmt(can.reduce((s,r)=>s+r.footprintBytes,0))}，再清理空闲后台`:'没有能关的应用';
 document.getElementById('bg').textContent=`另有 ${DATA.processes.length} 个空闲系统后台进程，「照办」时一并正常结束（不单列）。`;
}
function find(id){for(const g of groups)for(const r of g.items)if(r.bundleID===id)return r}
function toggle(i,range){const r=rows[i];if(range&&last!==null){const [a,b]=[Math.min(last,i),Math.max(last,i)];for(let k=a;k<=b;k++)if(!lockedRow(rows[k]))picked.add(rows[k].bundleID)}else{picked.has(r.bundleID)?picked.delete(r.bundleID):picked.add(r.bundleID)}last=i;cur=i;render()}
function move(list,from,to){return list.filter(x=>{if(from.includes(x)){to.push(x);return false}return true})}
function act(kind,items){
 const can=groups[0],prot=groups[1];let text;
 if(kind==='close'){items=items.filter(r=>r.g==='can');can.items=can.items.filter(r=>!items.includes(r));text=`已正常关闭 ${items.length} 个，省约 ${fmt(items.reduce((s,r)=>s+r.footprintBytes,0))}；还剩 ${can.items.length} 个能关`;undoStack.push(()=>{can.items.push(...items);can.items.sort((a,b)=>b.footprintBytes-a.footprintBytes);return `已重新打开 ${items.length} 个（窗口和没存的内容回不来）`})}
 if(kind==='protect'){items=items.filter(r=>r.g==='can');can.items=can.items.filter(r=>!items.includes(r));items.forEach(r=>{r.g='prot';r.reason='user';r.detail='用户添加'});prot.items.unshift(...items);text=`已把 ${items.length} 个加入保护，以后不会关`;undoStack.push(()=>{prot.items=prot.items.filter(r=>!items.includes(r));items.forEach(r=>{r.g='can';r.reason='all';r.detail='未受保护'});can.items.push(...items);can.items.sort((a,b)=>b.footprintBytes-a.footprintBytes);return `已移出保护 ${items.length} 个`})}
 if(kind==='unprotect'){items=items.filter(r=>r.g==='prot'&&r.reason==='user');prot.items=prot.items.filter(r=>!items.includes(r));items.forEach(r=>{r.g='can';r.reason='all';r.detail='未受保护'});can.items.push(...items);text=`已移出保护 ${items.length} 个，现在可以关`;undoStack.push(()=>{can.items=can.items.filter(r=>!items.includes(r));items.forEach(r=>{r.g='prot';r.reason='user';r.detail='用户添加'});prot.items.unshift(...items);return `已改回保护 ${items.length} 个`})}
 picked.clear();toast(text);render();
}
function toast(t){const e=document.getElementById('toast');document.getElementById('toastText').textContent=t;e.classList.add('show')}
function undo(){const f=undoStack.pop();if(!f)return;toast(f());render()}
document.getElementById('undo').onclick=undo;
document.getElementById('aClose').onclick=()=>act('close',[...picked].map(find));
document.getElementById('aProtect').onclick=()=>act('protect',[...picked].map(find));
document.getElementById('aUnprotect').onclick=()=>act('unprotect',[...picked].map(find));
document.getElementById('aCancel').onclick=()=>{picked.clear();render()};
document.getElementById('sgDo').onclick=()=>act('close',[...groups[0].items]);
document.getElementById('sgPeek').onclick=()=>{groups[0].items.forEach(r=>picked.add(r.bundleID));render()};
const pv=document.getElementById('pv');
function preview(){const r=rows[cur];if(!r)return;document.getElementById('pvName').textContent=r.name;document.getElementById('pvMem').textContent=fmt(r.footprintBytes);
 document.getElementById('pvWhy').textContent=r.g==='can'?'未受保护：「照办」或勾选后「正常关闭」会关它；有没存的内容会停在保存提示。':r.g==='prot'?('受保护：'+r.detail+(r.reason==='user'?'（你加的，可以移出）':'（内置，锁定）')):'系统界面进程，轻仪不处理。';
 document.getElementById('pvMore').textContent=(r.bundleID||'')+' · PID '+r.pid;pv.classList.add('show')}
document.addEventListener('keydown',e=>{
 if(pv.classList.contains('show')){if(e.key===' '||e.key==='Escape'){pv.classList.remove('show');e.preventDefault()}return}
 if(e.key==='ArrowDown'){cur=Math.min(rows.length-1,cur+1);render();e.preventDefault()}
 else if(e.key==='ArrowUp'){cur=Math.max(0,cur-1);render();e.preventDefault()}
 else if(e.key===' '){preview();e.preventDefault()}
 else if((e.key==='x'||e.key==='X')&&!e.metaKey){if(rows[cur]&&!lockedRow(rows[cur]))toggle(cur,false)}
 else if(e.key==='Escape'){picked.clear();render()}
 else if(e.metaKey&&e.key==='a'){groups.forEach(g=>g.items.filter(r=>!lockedRow(r)).forEach(r=>picked.add(r.bundleID)));render();e.preventDefault()}
 else if(e.metaKey&&e.key==='z'){undo();e.preventDefault()}
 else if(e.metaKey&&e.key==='Enter'){const r=rows[cur];if(r&&r.g==='can')act('close',[r])}
});
build();render();
</script></body></html>"""


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("output")
    parser.add_argument("--app", default="/Applications/LiteGauge.app")
    args = parser.parse_args()
    exe = Path(args.app) / "Contents/MacOS/LiteGauge"
    data = json.loads(subprocess.run([str(exe), "care", "reclaim", "--dry-run", "--json"], capture_output=True, text=True,
                                     check=True, timeout=120).stdout)
    apps = data["apps"]
    protected = data["protectedApps"]
    counts = (f"可以关 {len(apps)} 个、受保护 {sum(1 for a in protected if a['reason'] != 'system')} 个、"
              f"系统界面 {sum(1 for a in protected if a['reason'] == 'system')} 个，另有 {len(data['processes'])} 个空闲后台进程")
    from datetime import datetime
    page = (PAGE.replace("__DATA__", json.dumps(data, ensure_ascii=False))
            .replace("__COUNTS__", counts).replace("__WHEN__", datetime.now().strftime("%Y-%m-%d %H:%M")))
    Path(args.output).write_text(page)
    print(args.output)


if __name__ == "__main__":
    main()
