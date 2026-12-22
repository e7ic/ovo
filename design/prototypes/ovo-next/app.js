// OVO 新版产品原型。所有服务、授权和系统状态都是模拟的，不接触真实系统。
{
const $ = (s) => document.querySelector(s);
const esc = (v) => String(v).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const icon = (n, c = '') => `<img src="icons/${n}.png" alt="" class="${c}">`;

const services = () => [
  { id: 'studio', dir: '~/code/studio', kind: 'Vite', cmd: 'npm run dev', port: 5173, on: true },
  { id: 'shop-api', dir: '~/code/shop-api', kind: 'Node', cmd: 'npm start', port: 3001, on: false },
  { id: 'docs', dir: '~/code/docs', kind: 'Astro', cmd: 'npm run dev', port: 4321, on: true },
  { id: 'shop-admin', dir: '~/code/shop-admin', kind: 'Next.js', cmd: 'npm run dev', port: 3000, on: true },
];
const site = (id, name, domain, svc, ico, pin) => ({ id, name, domain, svc, icon: ico, pin: !!pin, paused: false, follow: true, port: '' });
const scenes = {
  daily: () => ({
    sites: [site('s1', 'Studio', 'studio.test', 'studio', 'studio', true), site('s2', 'API', 'api.test', 'shop-api', 'api'), site('s3', '文档', 'docs.test', 'docs', 'docs')],
    mac: { ready: true, conflict: false, login: true, on: true }, page: 's1',
  }),
  first: () => ({ sites: [], mac: { ready: false, conflict: false, login: true, on: true }, page: null }),
  conflict: () => ({ ...scenes.daily(), mac: { ready: true, conflict: true, login: true, on: true } }),
};
const load = (name) => ({ scene: name, svcs: services(), ignored: [], sel: null, drafts: {}, toast: null, dlg: null, query: null, removing: false, n: 10, ...scenes[name]() });
let S = load('daily');
let undo = null;
let after = null; // 授权通过后要做的事

const svcOf = (s) => S.svcs.find((v) => v.id === s.svc);
const portOf = (s) => (s.follow ? svcOf(s)?.port : Number(s.port));
const live = (s) => (s.follow ? svcOf(s)?.on : S.svcs.some((v) => v.on && v.port === Number(s.port)));
const state = (s) => {
  if (!S.mac.ready) return ['待设置', 'wa'];
  if (!S.mac.on || s.paused) return ['已暂停', ''];
  if (S.mac.conflict) return ['暂时打不开', 'wa'];
  return live(s) ? [`正常 · :${portOf(s)}`, 'ok'] : ['等待服务启动', 'wa'];
};
const found = () => S.svcs.filter((v) => v.on && !S.ignored.includes(v.id) && !S.sites.some((s) => s.svc === v.id || (!s.follow && Number(s.port) === v.port)));
const isTest = (d) => /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\.test$/.test(d);
const isDomain = (d) => /^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z0-9]([a-z0-9-]*[a-z0-9])?$/.test(d);
const say = (t, u) => { S.toast = t; undo = u || null; };

/* ---------- 视图 ---------- */
function mainView() {
  const up = S.sites.filter((s) => state(s)[1] === 'ok').length;
  const sum = !S.mac.ready ? '先挑一个项目，给它一个地址' : S.mac.conflict ? '有一件事需要你处理' : !S.mac.on ? '已全部暂停' : S.sites.length ? `${up} 个地址正常使用中` : '还没有地址';
  const f = found();
  const q = (S.query || '').toLowerCase();
  const list = S.sites.filter((s) => !q || (s.name + s.domain).toLowerCase().includes(q)).sort((a, b) => b.pin - a.pin);
  return `<div class="hd">${icon('ovo')}<div><h2>OVO</h2><p>${sum}</p></div><button class="ic" data-do="search" aria-label="搜索地址">${icon('search')}</button></div>
  <div class="bd">
  ${S.query !== null ? `<input type="text" id="q" aria-label="搜索" placeholder="搜索名称或域名" value="${esc(S.query)}">` : ''}
  ${S.mac.conflict ? `<div class="card w1"><h4>443 端口被 nginx 占用</h4><p>你的地址暂时打不开。退出 nginx 后，OVO 会自己恢复。</p><div><button class="b" data-do="mac">查看处理方法</button></div></div>` : ''}
  ${f.length ? `<h3>${S.mac.ready ? '发现正在运行的服务' : `发现 ${f.length} 个正在运行的服务`}</h3>` + f.map((v) => `<div class="row found"><div class="t">${icon('terminal', 'i')}<div><b>${esc(v.id)}</b><span>${v.kind} · :${v.port} · ${esc(v.dir)}</span></div></div><button class="tx" data-do="ignore" data-id="${v.id}">忽略</button><button class="b p" data-do="add" data-id="${v.id}">添加</button></div>`).join('') : ''}
  ${S.sites.length ? '<h3>我的地址</h3>' : ''}
  ${list.map((s) => { const [t, c] = state(s); return `<div class="row ${S.sel === s.id ? 'on' : ''}"><button data-do="sel" data-id="${s.id}">${icon(s.icon, 'i')}<div><b>${esc(s.name)}${s.pin ? icon('favorite') : ''}</b><span>${esc(s.domain)}</span><span class="${c}">${t}</span></div></button><button class="ic" data-do="open" data-id="${s.id}" aria-label="在浏览器打开 ${esc(s.name)}">${icon('open')}</button></div>`; }).join('')}
  ${S.sites.length && !list.length ? '<p class="hint">没有匹配的地址。</p>' : ''}
  ${!f.length && !S.sites.length ? '<div class="card"><h4>启动你的开发服务</h4><p>像平常一样运行 npm run dev，OVO 会在这里显示它。</p></div>' : ''}
  </div>
  <div class="ft"><button class="b" data-do="new">${icon('add')}手动添加</button><span class="sp"></span><button class="b" data-do="mac">${icon('settings')}这台 Mac</button></div>`;
}

const draftOf = (s) => S.drafts[s.id] || { name: s.name, domain: s.domain, follow: s.follow, port: s.port };
const dirty = (s) => { const d = S.drafts[s.id]; return d && ['name', 'domain', 'follow', 'port'].some((k) => d[k] !== s[k]); };
const cleanDomain = (d) => d.trim().toLowerCase();
function problem(d, id) {
  const dm = cleanDomain(d.domain);
  if (!d.name.trim()) return '请填写名称。';
  if (!isDomain(dm)) return '域名格式不对，例如 studio.test。';
  if (S.sites.some((s) => s.id !== id && s.domain === dm)) return '这个域名已经被另一个地址使用。';
  const p = Number(d.port);
  if (!d.follow && !(Number.isInteger(p) && p > 0 && p < 65536)) return '端口需要是 1 到 65535 之间的数字。';
  if (!d.follow && [80, 443].includes(p)) return '80 和 443 是 OVO 的入口，请用你的服务端口。';
  return '';
}
const hintOf = (d, id) => problem(d, id) || (isTest(cleanDomain(d.domain)) ? '保存后立即生效，不需要密码。' : '自定义域名要写入 Hosts，保存时会请求一次密码。');

function siteView(s) {
  const d = draftOf(s), v = svcOf(s), [t, c] = state(s);
  const wait = t === '等待服务启动';
  return `<div class="hd">${icon(s.icon)}<div><h2>${esc(s.name)}</h2><p class="${c}">${t}</p></div><button class="ic" data-do="pin" data-id="${s.id}" aria-label="${s.pin ? '取消置顶' : '置顶'}" aria-pressed="${s.pin}" style="opacity:${s.pin ? 1 : 0.5}">${icon('favorite')}</button><button class="ic" data-do="close" aria-label="关闭详情">${icon('close')}</button></div>
  <div class="bd">
  <div class="card addr"><strong>https://${esc(s.domain)}</strong><button class="ic" data-do="copy" data-id="${s.id}" aria-label="复制地址">${icon('copy')}</button></div>
  ${wait ? `<div class="card w1"><h4>服务没有在运行</h4><p>${s.follow ? `上次来自 ${esc(v.dir)}。` : `没有服务在使用 :${esc(s.port)}。`}像平常一样启动它，地址会自己恢复，打开着的页面也会自动刷新。</p></div>` : ''}
  <h3>连接到</h3>
  <div class="seg">${v ? `<button data-do="follow" data-id="${s.id}" aria-pressed="${d.follow}"><b>跟随项目</b><span>${esc(v.dir)}<br>端口变了自动跟上</span></button>` : ''}<button data-do="fixed" data-id="${s.id}" aria-pressed="${!d.follow}"><b>固定端口</b><span>始终连接你填写的端口</span></button></div>
  ${d.follow ? '' : `<label>端口<input type="text" id="f-port" inputmode="numeric" data-f="port" value="${esc(d.port)}"></label>`}
  <label>名称<input type="text" id="f-name" data-f="name" value="${esc(d.name)}"></label>
  <label>域名<input type="text" id="f-domain" data-f="domain" value="${esc(d.domain)}" autocapitalize="off" spellcheck="false"></label>
  <p class="hint" id="hint">${esc(hintOf(d, s.id))}</p>
  <div><button class="tx" data-do="del" data-id="${s.id}">删除这个地址</button></div>
  </div><div class="ft" id="sft">${siteFoot(s)}</div>`;
}
const siteFoot = (s) => dirty(s)
  ? `<button class="b" data-do="drop" data-id="${s.id}">放弃更改</button><span class="sp"></span><button class="b p" data-do="save" data-id="${s.id}" ${problem(draftOf(s), s.id) ? 'disabled' : ''}>保存</button>`
  : `<button class="b" data-do="pause" data-id="${s.id}">${icon(s.paused ? 'play' : 'pause')}${s.paused ? '恢复' : '暂停'}</button><span class="sp"></span><button class="b p" data-do="open" data-id="${s.id}">在浏览器打开</button>`;

const newDraft = () => (S.drafts.new ||= { name: '', domain: '', port: '', follow: false });
function newView() {
  const d = newDraft();
  return `<div class="hd">${icon('add')}<div><h2>手动添加</h2><p>用于没有自动出现的服务</p></div><button class="ic" data-do="close" aria-label="关闭详情">${icon('close')}</button></div>
  <div class="bd"><label>端口<input type="text" id="n-port" inputmode="numeric" data-f="port" placeholder="8080" value="${esc(d.port)}"></label>
  <label>名称<input type="text" id="n-name" data-f="name" placeholder="例如 Blog" value="${esc(d.name)}"></label>
  <label>域名<input type="text" id="n-domain" data-f="domain" placeholder="blog.test" value="${esc(d.domain)}" autocapitalize="off" spellcheck="false"></label>
  <p class="hint" id="hint">${esc(d.port || d.name ? hintOf(d, 'new') : 'HTTPS 会自动开启。')}</p></div>
  <div class="ft" id="sft">${newFoot()}</div>`;
}
const newFoot = () => `<span class="sp"></span><button class="b p" data-do="create" ${problem(newDraft(), 'new') ? 'disabled' : ''}>添加</button>`;

function macView() {
  const m = S.mac, r = m.ready;
  const line = (i, b, t) => `<div class="ln">${icon(i)}<div><b>${b}</b><span>${t}</span></div></div>`;
  const sw = (k, b, t) => `<div class="ln"><div><b>${b}</b><span>${t}</span></div><button class="sw" role="switch" aria-checked="${m[k]}" aria-label="${b}" data-do="sw" data-id="${k}"></button></div>`;
  return `<div class="hd">${icon('gateway')}<div><h2>这台 Mac</h2><p>${!r ? '还没有设置' : m.conflict ? '需要处理' : '一切就绪'}</p></div><button class="ic" data-do="close" aria-label="关闭详情">${icon('close')}</button></div>
  <div class="bd">
  ${m.conflict ? `<div class="card w1"><h4>nginx 正在使用 443 端口</h4><p>可能是 Homebrew 安装的 nginx。OVO 不会替你关闭别的程序。在终端运行：</p><p><code>brew services stop nginx</code></p><div><button class="b p" data-do="fixed443">我已退出 nginx，重新检查</button></div></div>` : ''}
  <div class="card">${line(r ? 'success' : 'info', '.test 域名', r ? '全部指向本机，新增地址不再需要密码' : '设置后，.test 域名指向本机')}
  ${line(!r ? 'info' : m.conflict ? 'warning' : 'success', '80 和 443 入口', !r ? '地址后面不用再写端口' : m.conflict ? '443 被占用' : '只接受本机访问')}
  ${line(r ? 'success' : 'info', '本机证书', r ? '已受信任，私钥保存在钥匙串' : '让浏览器信任 HTTPS')}</div>
  ${r ? `<div class="card">${sw('on', '转发全部地址', '关闭后所有地址显示“已暂停”')}${sw('login', '登录时启动', '开机后地址直接可用')}</div>` : ''}
  ${r && !S.removing ? '<div><button class="tx" data-do="rm">从这台 Mac 完全移除…</button></div>' : ''}
  ${S.removing ? '<div class="card w1"><h4>将移除这些内容</h4><ul><li>.test 域名设置</li><li>80 / 443 入口服务</li><li>OVO 证书及钥匙串里的私钥</li><li>OVO 写入的 Hosts 记录</li></ul><p>你的地址列表会保留，重新设置后可以继续用。</p><div><button class="b" data-do="rmno">取消</button> <button class="b p" data-do="rmyes">全部移除</button></div></div>' : ''}
  </div>${r ? '' : `<div class="ft"><span class="sp"></span><button class="b p" data-do="setup">${m.admin ? '继续设置' : '开始设置'}</button></div>`}`;
}

function webView() {
  const s = S.sites.find((x) => x.id === S.page);
  const msg = (i, h, p) => ['', `<div class="msg">${i ? icon(i) : ''}<h3>${h}</h3><p>${p}</p></div>`];
  let out;
  if (!s) out = msg('globe', '浏览器', '从 OVO 面板打开一个地址，会显示在这里。');
  else if (!S.mac.ready || S.mac.conflict) out = msg('', '无法访问此网站', `${esc(s.domain)} 拒绝了连接请求。`);
  else if (!S.mac.on || s.paused) out = msg('pause', `${esc(s.domain)} 已暂停`, '在菜单栏的 OVO 里恢复它。');
  else if (!live(s)) out = msg('ovo', `${esc(s.domain)} 在等你的服务`, `${s.follow ? esc(svcOf(s).dir) : `:${esc(s.port)}`} 没有在运行。启动后，这个页面会自动打开。`);
  else {
    const [a, b] = { studio: ['#1c8a55', '#d9f2c4'], docs: ['#1577a8', '#cfe9f7'], api: ['#b4501a', '#ffe0c7'] }[s.icon] || ['#5b2bd9', '#e2d9ff'];
    out = ['', s.icon === 'api' ? `<div class="app" style="--a:${a}"><header><b>${esc(s.name)}</b>200 OK</header><pre>{\n  "service": "shop-api",\n  "status": "ok"\n}</pre></div>`
      : `<div class="app" style="--a:${a};--b:${b}"><header><b>${esc(s.name)}</b><span>首页</span><span>项目</span></header><div><i></i><i></i><i></i></div></div>`];
  }
  return `<div class="tb"><i></i><i></i><i></i><span class="url">${s ? `https://${esc(s.domain)}` : '输入网址'}</span></div><div class="pg" aria-live="polite">${out[1]}</div>`;
}
const termView = () => `<div class="tb"><i></i><i></i><i></i><span>终端：你来启动和停止服务</span></div><ul>${S.svcs.map((v) => `<li><button data-do="svc" data-id="${v.id}" aria-label="${v.on ? '停止' : '启动'} ${v.id}">${v.on ? '停止' : '启动'}</button>${v.on ? `<button data-do="bump" data-id="${v.id}" aria-label="${v.id} 换端口重启">换端口</button>` : ''}<code>${v.id} <span class="off">$ ${v.cmd}</span> ${v.on ? `<b>:${v.port}</b>` : '<span class="off">未运行</span>'}</code></li>`).join('')}</ul>`;

function dlgView() {
  const d = S.dlg;
  if (!d) return '';
  const [i, h, p] = { admin: ['ovo', 'OVO 想要更改这台 Mac', '设置 .test 域名、80/443 入口，并导入本机证书。'], trust: ['lock', '信任 OVO 的本机证书？', '只用于你在这台 Mac 上的开发地址。这是最后一步。'], hosts: ['ovo', 'OVO 想要更改 Hosts', '写入你填写的自定义域名。'], remove: ['ovo', 'OVO 想要移除系统设置', '恢复这台 Mac 原来的状态。'] }[d];
  return `<div role="dialog" aria-modal="true" aria-label="${h}">${icon(i)}<h3>${h}</h3><p>${p}</p><p>模拟系统授权，不需要输入密码。</p><button class="p" data-do="yes" id="yes">允许</button><button data-do="no">取消</button></div>`;
}

function render() {
  const s = S.sites.find((x) => x.id === S.sel);
  if (S.sel && !s && !['new', 'mac'].includes(S.sel)) S.sel = null;
  const focus = document.activeElement?.id;
  const top = $('#main .bd')?.scrollTop, dtop = $('#detail .bd')?.scrollTop;
  $('#main').innerHTML = mainView();
  $('#detail').hidden = !S.sel;
  $('#detail').innerHTML = s ? siteView(s) : S.sel === 'new' ? newView() : S.sel === 'mac' ? macView() : '';
  $('#desk').classList.toggle('d', !!S.sel);
  $('#web').innerHTML = webView();
  $('#term').innerHTML = termView();
  $('#dlg').hidden = !S.dlg; $('#dlg').innerHTML = dlgView();
  $('#toast').hidden = !S.toast;
  $('#toast').innerHTML = S.toast ? `<span>${esc(S.toast)}</span>${undo ? '<button data-do="undo">撤销</button>' : '<button data-do="hush" aria-label="关闭提示">好</button>'}` : '';
  if (top) $('#main .bd').scrollTop = top;
  if (dtop && $('#detail .bd')) $('#detail .bd').scrollTop = dtop;
  document.querySelectorAll('[data-scene]').forEach((b) => b.setAttribute('aria-pressed', b.dataset.scene === S.scene));
  if (S.dlg) $('#yes').focus(); else if (focus) document.getElementById(focus)?.focus();
}

/* ---------- 动作 ---------- */
const need = (kind, fn) => { S.dlg = kind; after = fn; };
// 两次系统确认分开记录：第二步取消后，下次直接从证书信任继续。
const setup = (fn) => {
  const trust = () => need('trust', () => { S.mac.ready = true; fn(); });
  S.mac.admin ? trust() : need('admin', () => { S.mac.admin = true; trust(); });
};
const added = (dm) => say(S.mac.conflict ? `已添加 ${dm}，处理完 443 端口后可用` : S.mac.on ? `https://${dm} 可以用了` : `已添加 ${dm}，恢复转发后可用`);
function addSvc(v) {
  const base = v.id;
  let dm = `${base}.test`, n = 2;
  while (S.sites.some((s) => s.domain === dm)) dm = `${base}-${n++}.test`;
  const known = { studio: 'studio', docs: 'docs', 'shop-api': 'api' };
  const s = site(`s${S.n++}`, base, dm, v.id, known[v.id] || 'globe');
  S.sites.push(s);
  if (!S.page) S.page = s.id;
  added(dm);
}
const acts = {
  sel: (id) => { S.sel = S.sel === id ? null : id; },
  close: () => { S.sel = null; S.removing = false; },
  mac: () => { S.sel = S.sel === 'mac' ? null : 'mac'; S.removing = false; },
  new: () => { S.sel = S.sel === 'new' ? null : 'new'; },
  search: () => { S.query = S.query === null ? '' : null; },
  add: (id) => { const v = S.svcs.find((x) => x.id === id); S.mac.ready ? addSvc(v) : setup(() => addSvc(v)); },
  ignore: (id) => { S.ignored.push(id); say(`不再提示 ${id}`, () => { S.ignored = S.ignored.filter((x) => x !== id); }); },
  open: (id) => { if (!S.mac.ready) return setup(() => acts.open(id)); S.page = id; S.sel = null; },
  copy: (id) => { const s = S.sites.find((x) => x.id === id); const u = `https://${s.domain}`; const p = navigator.clipboard?.writeText(u); say(`已复制 ${u}`); p?.catch(() => { say('没能复制，请手动选择地址'); render(); }); },
  pin: (id) => { const s = S.sites.find((x) => x.id === id); s.pin = !s.pin; },
  pause: (id) => { const s = S.sites.find((x) => x.id === id); s.paused = !s.paused; say(s.paused ? `${s.name} 已暂停，其他地址不受影响` : `${s.name} 已恢复`); },
  del: (id) => { const i = S.sites.findIndex((x) => x.id === id); const [s] = S.sites.splice(i, 1); S.sel = null; say(`已删除 ${s.name}`, () => { S.sites.splice(i, 0, s); }); },
  follow: (id) => { const s = S.sites.find((x) => x.id === id); S.drafts[id] = { ...draftOf(s), follow: true, port: s.port }; },
  fixed: (id) => { const s = S.sites.find((x) => x.id === id); const d = draftOf(s); S.drafts[id] = { ...d, follow: false, port: d.port || String(portOf(s)) }; },
  drop: (id) => { delete S.drafts[id]; },
  save: (id) => {
    const s = S.sites.find((x) => x.id === id), d = { ...draftOf(s) };
    if (problem(d, id)) return;
    const dm = cleanDomain(d.domain);
    const go = () => { Object.assign(s, d, { name: d.name.trim(), domain: dm }); delete S.drafts[id]; say(`${s.name} 已保存，立即生效`); };
    dm !== s.domain && !isTest(dm) ? need('hosts', go) : go();
  },
  create: () => {
    const d = { ...newDraft() };
    if (problem(d, 'new')) return;
    const dm = cleanDomain(d.domain);
    const go = () => { const s = { ...site(`s${S.n++}`, d.name.trim(), dm, null, 'globe'), follow: false, port: d.port.trim() }; S.sites.push(s); delete S.drafts.new; S.sel = s.id; added(dm); };
    const step = () => (isTest(dm) ? go() : need('hosts', go));
    S.mac.ready ? step() : setup(step);
  },
  setup: () => setup(() => say('设置完成，以后添加 .test 地址不再需要密码')),
  sw: (k) => { S.mac[k] = !S.mac[k]; },
  fixed443: () => { S.mac.conflict = false; say('入口已恢复，全部地址重新可用'); },
  rm: () => { S.removing = true; }, rmno: () => { S.removing = false; },
  rmyes: () => need('remove', () => { S.mac.ready = false; S.mac.admin = false; S.mac.conflict = false; S.removing = false; say('已从这台 Mac 移除，地址列表已保留'); }),
  yes: () => { const f = after; S.dlg = null; after = null; f?.(); },
  no: () => { const half = S.dlg === 'trust'; S.dlg = null; after = null; say(half ? '还差信任证书这一步，下次从这里继续' : '已取消，没有更改任何设置'); },
  undo: () => { const f = undo; S.toast = null; undo = null; f?.(); },
  hush: () => { S.toast = null; undo = null; },
  svc: (id) => { const v = S.svcs.find((x) => x.id === id); v.on = !v.on; S.toast = null; },
  bump: (id) => {
    const v = S.svcs.find((x) => x.id === id);
    do v.port += 1; while (S.svcs.some((x) => x !== v && x.port === v.port));
    const s = S.sites.find((x) => x.svc === id && x.follow);
    if (s && S.mac.ready) say(`${s.name} 换到了 :${v.port}，地址不变`);
  },
};
document.addEventListener('click', (e) => {
  const sc = e.target.closest('[data-scene]');
  if (sc) { S = load(sc.dataset.scene); undo = after = null; return render(); }
  const b = e.target.closest('[data-do]');
  if (!b) return;
  const a = b.dataset.do, before = S.sel;
  acts[a](b.dataset.id);
  render();
  if (a === 'search') $('#q')?.focus();
  else if (S.sel && S.sel !== before) $('#detail [data-do=close]')?.focus({ preventScroll: true });
});
document.addEventListener('input', (e) => {
  if (e.target.id === 'q') { S.query = e.target.value; render(); return; }
  const f = e.target.dataset.f;
  if (!f) return;
  const isNew = S.sel === 'new', s = S.sites.find((x) => x.id === S.sel);
  const d = isNew ? newDraft() : (S.drafts[s.id] = { ...draftOf(s) });
  const slug = (n) => n.trim().toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
  if (isNew && f === 'name' && (!d.domain || d.domain === `${slug(d.name)}.test`)) {
    d.domain = slug(e.target.value) ? `${slug(e.target.value)}.test` : '';
    $('#n-domain').value = d.domain;
  }
  d[f] = e.target.value;
  $('#hint').textContent = hintOf(d, isNew ? 'new' : s.id);
  $('#sft').innerHTML = isNew ? newFoot() : siteFoot(s);
});
document.addEventListener('keydown', (e) => {
  if (e.key !== 'Escape') return;
  if (S.dlg) acts.no(); else if (S.sel) acts.close(); else return;
  render();
});

const start = (d) => { if (d?.svcs && d?.sites) S = { ...S, ...d, dlg: null }; render(); };
window.claude?.hot?.snapshot?.(() => S);
window.claude?.hot?.ready ? window.claude.hot.ready(start) : start(window.claude?.hot?.data);
}
