import { useEffect, useRef, useState } from 'react';
import { ArrowClockwise, ArrowLeft, ArrowRight, ArrowSquareOut, Check, CheckCircle, Circle, Copy, GearSix, Globe, Info, Link, LockKey, MagnifyingGlass, OvoIcon, Pause, Play, Plus, ShieldCheck, SiteIcon, Star, TerminalWindow, WarningCircle, X } from './icons.jsx';
import { initialSites, emptyDraft, validateDraft, suggestedDomain } from './model.js';

const scenarios = [['home', '主面板'], ['detail', '站点详情'], ['new', '新增与授权'], ['error', '故障处理']];
const cloneSites = () => initialSites.map(site => ({ ...site }));
const addressOf = site => `${site.https ? 'https' : 'http'}://${site.domain}`;

function Status({ type = 'ready', children }) {
  return <span className={`status status-${type}`}><Circle weight="fill" size={6} />{children}</span>;
}

function IconButton({ label, children, onClick, className = '', ...props }) {
  return <button type="button" className={`icon-button ${className}`} aria-label={label} title={label} onClick={onClick} {...props}>{children}</button>;
}

function Step({ icon: Icon = CheckCircle, title, subtitle, state = 'ready', end }) {
  return <div className={`check-step step-${state}`}><Icon size={21} weight="duotone" /><div><strong>{title}</strong>{subtitle && <span>{subtitle}</span>}</div>{end && <small>{end}</small>}</div>;
}

export function App() {
  const [sites, setSites] = useState(cloneSites);
  const [scenario, setScenario] = useState('home');
  const [selection, setSelection] = useState(null);
  const [open, setOpen] = useState(true);
  const [running, setRunning] = useState(true);
  const [query, setQuery] = useState('');
  const [drafts, setDrafts] = useState({});
  const [errors, setErrors] = useState({});
  const [newStage, setNewStage] = useState('form');
  const [firstSetup, setFirstSetup] = useState(false);
  const [certificateReady, setCertificateReady] = useState(true);
  const [checking, setChecking] = useState(false);
  const [serviceRestored, setServiceRestored] = useState(false);
  const [toast, setToast] = useState('');
  const [previewURL, setPreviewURL] = useState('');
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [compact, setCompact] = useState(false);
  const [completedSite, setCompletedSite] = useState(null);
  const titleRef = useRef(null);
  const searchRef = useRef(null);
  const triggerRef = useRef(null);
  const timerRef = useRef(null);
  const checkTimerRef = useRef(null);
  const selectedSite = sites.find(site => site.id === selection);
  const draftKey = selection === 'new' ? 'new' : selectedSite?.id;
  const draft = drafts[draftKey] ?? (selectedSite ? { ...selectedSite } : { ...emptyDraft });
  const visibleSites = sites.filter(site => `${site.name} ${site.domain} ${site.target}`.toLowerCase().includes(query.toLowerCase())).sort((a, b) => Number(b.favorite) - Number(a.favorite));
  const readyCount = sites.filter(site => site.enabled && site.health === 'ready').length;
  const problemSites = sites.filter(site => site.enabled && site.health === 'down');
  const pendingCount = sites.filter(site => site.enabled && site.health === 'unknown').length;
  const isAuthorizing = selection === 'new' && (newStage === 'auth' || newStage === 'progress');
  const selectedHealth = !running || selectedSite?.enabled === false ? 'paused' : selectedSite?.health;
  const dirty = selectedSite && ['name', 'domain', 'target', 'https'].some(key => draft[key] !== selectedSite[key]);
  const statusLabel = site => !running || !site.enabled ? '已暂停' : site.health === 'down' ? '服务未启动' : site.health === 'unknown' ? '尚未检查' : '可连接';
  const notify = message => setToast(message);

  useEffect(() => {
    if (!toast) return;
    const id = setTimeout(() => setToast(''), 2800);
    return () => clearTimeout(id);
  }, [toast]);

  useEffect(() => {
    if (selection && open) titleRef.current?.focus({ preventScroll: true });
    if (!selection && open) (triggerRef.current?.isConnected ? triggerRef.current : document.querySelector('.menu-trigger'))?.focus({ preventScroll: true });
    setChecking(false);
    clearTimeout(checkTimerRef.current);
  }, [selection, open]);

  useEffect(() => {
    if (newStage === 'auth' || previewURL) document.querySelector('[role="dialog"] button')?.focus();
    else (titleRef.current ?? document.querySelector('.menu-trigger'))?.focus({ preventScroll: true });
  }, [newStage, previewURL]);

  useEffect(() => () => { clearTimeout(timerRef.current); clearTimeout(checkTimerRef.current); }, []);

  function select(next, trigger) {
    triggerRef.current = trigger ?? null;
    setErrors({});
    setSettingsOpen(false);
    setSelection(current => next === 'new' && newStage === 'success' ? 'new' : current === next ? null : next);
    if (next === 'new' && newStage === 'success') setNewStage('form');
  }

  function closeDetail() {
    if (isAuthorizing) return;
    setSelection(null);
    setErrors({});
    triggerRef.current?.focus({ preventScroll: true });
  }

  function closeGroup() {
    if (isAuthorizing) return;
    setOpen(false);
    setSettingsOpen(false);
    document.querySelector('.menu-trigger')?.focus({ preventScroll: true });
  }

  function changeScenario(next) {
    clearTimeout(timerRef.current);
    clearTimeout(checkTimerRef.current);
    setScenario(next);
    setOpen(true);
    setSettingsOpen(false);
    setErrors({});
    setQuery('');
    setNewStage('form');
    setChecking(false);
    setPreviewURL('');
    setToast('');
    setFirstSetup(next === 'new');
    setCertificateReady(next !== 'new');
    setRunning(true);
    if (next === 'new') {
      setSites([]);
      setSelection('new');
    } else {
      setSites(cloneSites());
      setSelection(next === 'home' ? null : next === 'error' ? 'api' : 'studio');
      setServiceRestored(false);
    }
  }

  function changeDraft(field, value) {
    setDrafts(current => {
      const next = { ...draft, [field]: value };
      if (field === 'name' && selection === 'new' && (!draft.domain || draft.domain === suggestedDomain(draft.name))) next.domain = suggestedDomain(value);
      return { ...current, [draftKey]: next };
    });
    setErrors(current => ({ ...current, [field]: undefined }));
  }

  function submitDraft(event) {
    event?.preventDefault();
    const result = validateDraft(draft, sites, selectedSite?.id);
    setErrors(result.errors);
    if (!result.valid) return;
    setDrafts(current => ({ ...current, [draftKey]: result.value }));
    if (selection === 'new') setNewStage('review');
    else {
      clearTimeout(checkTimerRef.current);
      setChecking(false);
      setSites(current => current.map(site => site.id === selection ? { ...site, ...result.value, health: site.target !== result.value.target ? 'unknown' : site.health } : site));
      notify('更改已保存，其他站点保持连接');
    }
  }

  function authorize() {
    setNewStage('progress');
    timerRef.current = setTimeout(() => {
      const created = { ...draft, id: `site-${Date.now()}`, enabled: true, favorite: false, health: 'ready' };
      setSites(current => [...current, created]);
      setCompletedSite(created);
      setFirstSetup(false);
      if (created.https) setCertificateReady(true);
      setNewStage('success');
      setDrafts(current => { const next = { ...current }; delete next.new; return next; });
    }, 1100);
  }

  function checkSite() {
    setChecking(true);
    const currentId = selectedSite.id;
    checkTimerRef.current = setTimeout(() => {
      const remainsDown = currentId === 'api' && !serviceRestored;
      setChecking(false);
      setSites(current => current.map(site => site.id === currentId ? { ...site, health: remainsDown ? 'down' : 'ready' } : site));
      notify(remainsDown ? '目标服务仍未响应，请先启动服务' : '检查完成，所有连接步骤正常');
    }, 750);
  }

  async function copyAddress(site) {
    const url = addressOf(site);
    try { await navigator.clipboard.writeText(url); notify('访问地址已复制'); }
    catch { notify(`请复制地址：${url}`); }
  }

  function openSite(site) {
    if (!site.enabled || !running) { notify('站点已暂停，恢复后即可打开'); return; }
    if (site.health !== 'ready') { setSelection(site.id); notify('请先检查目标服务是否可连接'); return; }
    setPreviewURL(addressOf(site));
  }

  function onKeyDown(event) {
    if (event.key === 'Tab' && (newStage === 'auth' || previewURL)) {
      const buttons = [...document.querySelectorAll('[role="dialog"] button:not(:disabled)')];
      if (event.shiftKey && document.activeElement === buttons[0]) { event.preventDefault(); buttons.at(-1)?.focus(); }
      else if (!event.shiftKey && document.activeElement === buttons.at(-1)) { event.preventDefault(); buttons[0]?.focus(); }
    }
    if (event.key === 'Escape') {
      if (previewURL) setPreviewURL('');
      else if (newStage === 'auth') setNewStage('cancelled');
      else if (settingsOpen) setSettingsOpen(false);
      else if (selection) closeDetail();
      else closeGroup();
      event.preventDefault();
    }
    if (!isAuthorizing && !previewURL && (event.metaKey || event.ctrlKey)) {
      if (event.key.toLowerCase() === 'n') { event.preventDefault(); setOpen(true); setSelection('new'); setNewStage('form'); }
      if (event.key.toLowerCase() === 'f') { event.preventDefault(); setOpen(true); setSelection(null); requestAnimationFrame(() => searchRef.current?.focus()); }
      if (event.key.toLowerCase() === 's') { event.preventDefault(); if (selectedSite || (selection === 'new' && newStage === 'form')) submitDraft(); }
    }
  }

  function renderForm(isNew) {
    return <form className="site-form" onSubmit={submitDraft} noValidate id="site-form">
      {isNew && <div className="form-intro"><h3>从一个本地地址开始</h3><p>其他的，交给 OVO。</p></div>}
      <label htmlFor="target">本地服务地址</label>
      <div className={`input-wrap ${errors.target ? 'invalid' : ''}`}><TerminalWindow size={19} /><input id="target" name="target" placeholder="localhost:5173" value={draft.target} onChange={event => changeDraft('target', event.target.value)} aria-invalid={!!errors.target} aria-describedby={errors.target ? 'target-error' : undefined} autoComplete="off" spellCheck="false" /></div>
      {errors.target ? <span className="field-error" id="target-error">{errors.target}</span> : <span className="field-hint">填写端口，或粘贴本机 HTTP 地址</span>}
      <div className="field-pair"><div><label htmlFor="site-name">站点名称</label><input id="site-name" value={draft.name} placeholder="Studio" onChange={event => changeDraft('name', event.target.value)} aria-invalid={!!errors.name} />{errors.name && <span className="field-error">{errors.name}</span>}</div><div><label htmlFor="site-domain">开发域名</label><input id="site-domain" value={draft.domain} placeholder="studio.test" readOnly={!isNew} onChange={event => changeDraft('domain', event.target.value)} aria-invalid={!!errors.domain} autoComplete="off" spellCheck="false" />{errors.domain && <span className="field-error">{errors.domain}</span>}</div></div>
      <label className={`https-option ${isNew ? '' : 'is-readonly'}`}><span className="option-icon"><LockKey size={21} weight="duotone" /></span><span><strong>使用 HTTPS <small>{isNew ? '推荐' : '已配置'}</small></strong><span>在这台 Mac 上安全访问</span></span><input aria-label="使用 HTTPS" type="checkbox" checked={draft.https} disabled={!isNew} onChange={event => changeDraft('https', event.target.checked)} /><span className="switch" aria-hidden="true" /></label>
      {isNew && <div className="address-preview"><span>你的开发地址</span><strong><LockKey size={17} />{draft.https ? 'https' : 'http'}://{draft.domain || 'your-app.test'}</strong><small><ArrowRight size={14} /> {draft.target || '本地服务'}</small></div>}
    </form>;
  }

  function renderNew() {
    if (newStage === 'form') return <><div className="detail-scroll">{renderForm(true)}<div className="quiet-note"><ShieldCheck size={17} />仅在本机使用。保存前不会修改系统设置。</div></div><footer className="panel-footer"><button className="primary full" type="submit" form="site-form">创建并打开 <ArrowRight size={17} /></button></footer></>;
    if (newStage === 'success') return <><div className="detail-scroll success-view"><CheckCircle size={55} weight="duotone" /><h3>你的开发地址准备好了</h3><p>站点已配置，连接检查通过。</p><div className="address-preview"><strong>{completedSite && addressOf(completedSite)}</strong><small>{completedSite?.target}</small></div><Step title="本机域名已生效" subtitle="仅这台 Mac 可访问" />{completedSite?.https && <Step title="HTTPS 已就绪" subtitle="证书与信任配置完成" />}<Step title="目标服务可连接" subtitle="之后可随时在菜单栏打开" /></div><footer className="panel-footer"><button className="secondary" onClick={() => { setSelection(completedSite.id); setNewStage('form'); }}>查看站点</button><button className="primary" onClick={() => openSite(completedSite)}>打开站点 <ArrowSquareOut size={17} /></button></footer></>;
    return <><div className="detail-scroll"><div className="setup-intro"><ShieldCheck size={40} weight="duotone" /><h3>{newStage === 'progress' ? '正在准备你的开发地址' : newStage === 'cancelled' ? '配置尚未完成' : '完成这台 Mac 的配置'}</h3><p>{newStage === 'cancelled' ? '你取消了授权，填写的站点信息已保留。' : '下面是这次需要完成的内容。'}</p></div><div className="setup-summary"><Step icon={Globe} title={`登记 ${draft.domain}`} subtitle="将开发域名指向这台 Mac" state="neutral" />{firstSetup && <Step icon={Link} title="启用本机入口" subtitle="让地址无需追加端口" state="neutral" />}{!certificateReady && draft.https && <Step icon={LockKey} title="信任 OVO 的本机证书" subtitle="让浏览器接受本地 HTTPS" state="neutral" />}</div><div className="info-note"><Info size={18} /><span>macOS 将请求管理员授权。OVO 只管理自己的域名记录和证书。</span></div>{newStage === 'progress' && <div role="status" className="progress-note"><ArrowClockwise className="spin" size={19} />正在应用配置并检查连接…</div>}{newStage === 'auth' && <section className="auth-preview" role="dialog" aria-modal="true" aria-label="系统授权预演"><LockKey size={28} weight="duotone" /><strong>macOS 管理员授权</strong><p>这是交互预演，无需输入密码。</p><div><button className="secondary" onClick={() => setNewStage('cancelled')}>模拟取消</button><button className="primary" onClick={authorize}>模拟允许</button></div></section>}</div><footer className="panel-footer"><button className="secondary" disabled={isAuthorizing} onClick={event => { event.preventDefault(); setNewStage('form'); }}>返回编辑</button><button className="primary" disabled={isAuthorizing} onClick={() => setNewStage('auth')}>{newStage === 'cancelled' ? '继续配置' : '允许并配置'}<ArrowRight size={17} /></button></footer></>;
  }

  function renderSite() {
    const resultText = selectedHealth === 'down' ? '未响应' : ['paused', 'unknown'].includes(selectedHealth) ? '未检查' : '可连接';
    return <><div className="detail-scroll"><div className="site-title"><span className={`site-symbol ${selectedSite.id}`}><SiteIcon siteId={selectedSite.id} size={37} /></span><div><h3>{selectedSite.name}</h3><Status type={selectedHealth}>{statusLabel(selectedSite)}</Status></div><IconButton label={selectedSite.favorite ? '取消收藏' : '收藏站点'} onClick={() => setSites(current => current.map(site => site.id === selection ? { ...site, favorite: !site.favorite } : site))}><Star size={21} weight={selectedSite.favorite ? 'fill' : 'regular'} className={selectedSite.favorite ? 'favorite' : ''} /></IconButton></div><div className="address-card"><div><span>访问地址</span><strong>{addressOf(selectedSite)}</strong></div><IconButton label="复制访问地址" onClick={() => copyAddress(selectedSite)}><Copy size={19} /></IconButton></div>
      {selectedHealth === 'down' && <div className="fault-card"><WarningCircle size={22} weight="fill" /><div><strong>本地服务还没有启动</strong><p>OVO 已就绪，但无法连接 {selectedSite.target.replace('http://', '')}。</p></div></div>}
      {selectedHealth === 'paused' && <div className="info-note"><Pause size={18} /><span>站点已暂停。地址和配置保留，恢复后继续使用。</span></div>}
      {renderForm(false)}
      <div className="section-line"><h4>{dirty ? '已保存地址的检查结果' : '连接检查'}</h4><button className="text-button" disabled={checking || dirty || selectedHealth === 'paused'} onClick={checkSite}><ArrowClockwise size={14} className={checking ? 'spin' : ''} />{checking ? '检查中' : '重新检查'}</button></div>
      <div className="check-list"><Step title="域名与本机入口" end="已就绪" /><Step title={selectedSite.https ? 'HTTPS 证书' : 'HTTP 入口'} end="已就绪" /><Step title="目标服务" subtitle={selectedHealth === 'down' ? '请在项目中启动开发服务，再重新检查' : selectedHealth === 'unknown' ? '目标已更改，请重新检查连接' : undefined} icon={selectedHealth === 'down' ? WarningCircle : selectedHealth === 'unknown' ? Info : CheckCircle} state={selectedHealth === 'down' ? 'down' : ['paused', 'unknown'].includes(selectedHealth) ? 'neutral' : 'ready'} end={resultText} /></div>
    </div><footer className="panel-footer"><button className="secondary" onClick={() => { clearTimeout(checkTimerRef.current); setChecking(false); setSites(current => current.map(site => site.id === selection ? { ...site, enabled: !site.enabled } : site)); notify(selectedSite.enabled ? '站点已暂停，其他站点不受影响' : '站点已恢复'); }}>{selectedSite.enabled ? <Pause size={17} /> : <Play size={17} />}{selectedSite.enabled ? '暂停站点' : '恢复站点'}</button>{dirty ? <button className="primary" type="submit" form="site-form">保存更改<Check size={17} /></button> : <button className="primary" disabled={selectedHealth !== 'ready'} onClick={() => openSite(selectedSite)}>打开站点<ArrowSquareOut size={17} /></button>}</footer></>;
  }

  function renderSystem() {
    const tls = selection === 'https';
    if (tls && !certificateReady) return <><div className="detail-scroll"><div className="setup-intro"><LockKey size={45} weight="duotone" /><h3>HTTPS 尚未启用</h3><p>当前 HTTP 站点无需证书。添加 HTTPS 站点时，OVO 会引导你完成信任配置。</p></div><div className="info-note"><Info size={18} /><span>本机证书尚未生成或信任，HTTP 站点仍可正常使用。</span></div></div><footer className="panel-footer"><button className="secondary" onClick={closeDetail}>返回站点列表</button><button className="primary" onClick={() => { setSelection('new'); setNewStage('form'); }}>添加 HTTPS 站点<Plus size={17} /></button></footer></>;
    return <><div className="detail-scroll"><div className="setup-intro">{tls ? <ShieldCheck size={45} weight="duotone" /> : <Link size={45} weight="duotone" />}<h3>{tls ? '本机 HTTPS 已就绪' : '本地入口已连接'}</h3><p>{tls ? '开发地址的证书由 OVO 在本机管理。' : '你的开发地址只在这台 Mac 上生效。'}</p></div><div className="check-list"><Step title={tls ? 'OVO 本机根证书' : '开发域名'} subtitle={tls ? '这台 Mac 已信任' : `${sites.length} 个站点已登记`} end="正常" /><Step title={tls ? '站点证书' : '标准入口'} subtitle={tls ? '覆盖所有启用 HTTPS 的站点' : 'HTTP 80 · HTTPS 443'} end="正常" /><Step title={tls ? '私钥保管' : '本机转发'} subtitle={tls ? '保存在本机钥匙串中' : '只接收本机连接'} end="正常" /></div><div className="info-note"><Info size={18} /><span>{tls ? '部分浏览器和开发运行时使用独立的证书信任配置。如果它们仍然报错，请检查对应信任设置。' : 'OVO 不修改系统代理或 VPN 设置。端口有冲突时，会明确提示，不会停止其他程序。'}</span></div></div><footer className="panel-footer"><button className="secondary" onClick={closeDetail}>返回站点列表</button><button className="primary" onClick={() => notify('检查完成，本机接入正常')}>重新检查<ArrowClockwise size={17} /></button></footer></>;
  }

  return <main className={`prototype ${compact ? 'force-compact' : ''}`} onKeyDown={onKeyDown}>
    <header className="review-bar"><div className="review-brand"><OvoIcon size={28} /><strong>OVO</strong><span>macOS 交互稿</span></div><nav aria-label="预览场景">{scenarios.map(([key, name]) => <button key={key} className={scenario === key ? 'active' : ''} aria-pressed={scenario === key} disabled={isAuthorizing} onClick={() => changeScenario(key)}>{name}</button>)}</nav><div className="review-tools"><button onClick={() => setCompact(value => !value)} aria-pressed={compact}>{compact ? '标准宽度' : '窄屏预览'}</button></div></header>
    <div className="desktop" onPointerDown={event => { if (event.target === event.currentTarget) closeGroup(); }}>
      <div className="stage-caption"><span>MACOS FIRST / MIT OPEN SOURCE</span><p>你的开发地址，<br />随手可达。</p><small>点击站点，在左侧展开。<br />点击空白处收起，输入的草稿会保留。</small></div>
      <div className="menu-strip"><span className="menu-hint">菜单栏</span><button aria-label="打开或关闭 OVO 面板" className={`menu-trigger ${open ? 'selected' : ''}`} onClick={() => { if (!isAuthorizing) setOpen(value => !value); }}><OvoIcon size={23} /></button></div>
      {open && <div className={`panel-group ${selection ? 'has-detail' : ''}`} data-testid="panel-group">
        {selection && <section className="panel detail-panel" aria-label="详情面板" data-testid="detail-panel"><header className="detail-header"><button className="detail-back" onClick={closeDetail} disabled={isAuthorizing} aria-label="返回主面板"><ArrowLeft size={18} /></button><h2 ref={titleRef} tabIndex={-1}>{selection === 'new' ? '添加站点' : selectedSite ? '站点详情' : selection === 'https' ? 'HTTPS' : '本机接入'}</h2>{dirty && <span className="draft-label">未保存</span>}<IconButton label="收起详情" onClick={closeDetail} disabled={isAuthorizing}><X size={18} /></IconButton></header>{selection === 'new' ? renderNew() : selectedSite ? renderSite() : renderSystem()}</section>}
        <section className="panel main-panel" aria-label="OVO 主面板" data-testid="main-panel" inert={isAuthorizing ? true : undefined}><header className="main-header"><div><h1>OVO <span>本地开发</span></h1><p>{running ? '让每一个开发地址，都好用。' : '转发已暂停，配置为你保留。'}</p></div><OvoIcon size={49} className="brand-mark" /></header>
          <div className="main-content"><div className={`gateway-card ${!running ? 'is-paused' : ''}`}><div className="gateway-line"><ShieldCheck size={23} weight="fill" /><strong>{firstSetup ? '准备好你的第一个地址' : running ? '本地网关已开启' : '本地网关已暂停'}</strong><button className="gateway-toggle" disabled={firstSetup} aria-label={running ? '暂停全部转发' : '恢复全部转发'} onClick={() => { clearTimeout(checkTimerRef.current); setChecking(false); setRunning(value => !value); }}>{running ? <Pause size={17} weight="fill" /> : <Play size={17} weight="fill" />}</button></div><p>{firstSetup ? '添加站点后，OVO 会引导你完成配置。' : running ? `${readyCount} 个站点可连接${problemSites.length ? ` · ${problemSites.length} 个需要处理` : pendingCount ? ` · ${pendingCount} 个待检查` : ' · 一切就绪'}` : '暂停期间，不向本地服务转发请求。'}</p></div>
            <div className="sites-heading"><h2>我的站点 <span>{sites.length}</span></h2><span>仅本机</span></div>
            {sites.length > 0 && <div className="search-wrap"><MagnifyingGlass size={16} /><input ref={searchRef} aria-label="搜索站点" placeholder="搜索站点或地址" value={query} onChange={event => setQuery(event.target.value)} /><kbd>⌘ F</kbd></div>}
            <div className="site-list">{visibleSites.map(site => <div className={`site-row ${selection === site.id ? 'is-selected' : ''}`} key={site.id}><button className="site-select" aria-label={`查看 ${site.name} 站点`} aria-expanded={selection === site.id} onClick={event => select(site.id, event.currentTarget)}><span className={`site-symbol ${site.id}`}><SiteIcon siteId={site.id} size={32} /></span><span className="site-info"><span className="site-name">{site.name}{site.favorite && <Star size={12} weight="fill" />}</span><span className="site-domain">{site.domain}</span><span className="site-meta"><Status type={!running || !site.enabled ? 'paused' : site.health}>{statusLabel(site)}</Status><span>:{new URL(site.target).port || '80'}</span></span></span></button><IconButton label={`打开 ${site.name}`} className="open-site" onClick={() => openSite(site)}><ArrowSquareOut size={19} /></IconButton></div>)}{sites.length > 0 && !visibleSites.length && <div className="empty-search"><MagnifyingGlass size={26} /><strong>没有找到站点</strong><button className="text-button" onClick={() => setQuery('')}>清除搜索</button></div>}{sites.length === 0 && <div className="empty-state"><Globe size={43} weight="duotone" /><h3>第一个站点，从这里开始</h3><p>把 localhost:3000<br />变成你熟悉的开发地址。</p><button className="secondary" onClick={event => select('new', event.currentTarget)}><Plus size={16} />添加第一个站点</button></div>}</div>
            <div className="access-grid"><button className={`access-card ${selection === 'https' ? 'is-selected' : ''}`} disabled={firstSetup} onClick={event => select('https', event.currentTarget)}><LockKey size={21} weight="duotone" /><div><strong>HTTPS</strong><span>{certificateReady ? '证书已就绪' : '尚未启用'}</span></div>{certificateReady ? <Check size={14} /> : <Info size={14} />}</button><button className={`access-card ${selection === 'system' ? 'is-selected' : ''}`} disabled={firstSetup} onClick={event => select('system', event.currentTarget)}><Link size={21} weight="duotone" /><div><strong>本机接入</strong><span>{firstSetup ? '等待配置' : '域名与端口正常'}</span></div><Check size={14} /></button></div>
            {!firstSetup && running && problemSites.length > 0 && <button className="attention-note" onClick={event => select(problemSites[0].id, event.currentTarget)}><WarningCircle size={18} weight="duotone" /><span><strong>{problemSites[0].name} 服务还未启动</strong><small>地址已配置，检查本地服务即可。</small></span><ArrowRight size={17} /></button>}
          </div><footer className="panel-footer main-footer"><button className={`add-site-button ${selection === 'new' ? 'is-active' : ''}`} onClick={event => { select('new', event.currentTarget); if (newStage === 'success') setNewStage('form'); }}><Plus size={19} />添加站点<kbd>⌘ N</kbd></button><div className="settings-anchor"><IconButton label="OVO 设置" aria-expanded={settingsOpen} onClick={() => setSettingsOpen(value => !value)}><GearSix size={21} weight="duotone" /></IconButton>{settingsOpen && <div className="settings-menu"><strong>OVO · 本地开发</strong><button onClick={() => { setSettingsOpen(false); setSelection('system'); }}>查看本机接入</button><button onClick={() => { setSettingsOpen(false); setSites([]); setSelection(null); setFirstSetup(true); setCertificateReady(false); }}>查看首次使用状态</button><button onClick={() => { setDrafts({}); setErrors({}); setSettingsOpen(false); notify('未提交草稿已清除'); }}>放弃未提交的草稿</button><span>交互原型 · MIT</span></div>}</div></footer></section>
      </div>}
      {!open && <button className="reopen-hint" onClick={() => setOpen(true)}><OvoIcon size={25} />点击菜单栏图标，继续使用 OVO<ArrowRight size={16} /></button>}
    </div>
    <footer className="review-footer"><span><Info size={14} />交互原型 · 示例数据 · 不修改系统配置</span><div>{selection === 'api' && <button disabled={serviceRestored} onClick={() => { setServiceRestored(true); notify('示例后端已启动，现在可重新检查连接'); }}>{serviceRestored ? '示例服务已启动' : '模拟启动 API 服务'}</button>}<button disabled={isAuthorizing} onClick={() => { setDrafts({}); changeScenario(scenario); }}>重置当前场景</button></div></footer>
    {toast && <div role="status" className="toast"><CheckCircle size={18} />{toast}</div>}
    {previewURL && <div className="preview-overlay" onPointerDown={event => { if (event.target === event.currentTarget) setPreviewURL(''); }}><section role="dialog" aria-modal="true" aria-label="打开站点预览" className="browser-preview"><header><Globe size={19} /><span>{previewURL}</span><IconButton label="关闭站点预览" onClick={() => setPreviewURL('')}><X size={18} /></IconButton></header><div><CheckCircle size={42} weight="duotone" /><h3>站点已打开</h3><p>正式应用会在默认浏览器打开这个地址。<br />这里仅演示交互，不会连接你的本地服务。</p><button className="primary" onClick={() => setPreviewURL('')}>返回 OVO</button></div></section></div>}
  </main>;
}
