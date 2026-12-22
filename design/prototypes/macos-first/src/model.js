export const initialSites = [
  {
    id: 'studio',
    name: 'Studio',
    domain: 'studio.test',
    target: 'http://127.0.0.1:5173',
    https: true,
    enabled: true,
    favorite: true,
    health: 'ready',
  },
  {
    id: 'api',
    name: 'API',
    domain: 'api.test',
    target: 'http://127.0.0.1:3001',
    https: true,
    enabled: true,
    favorite: false,
    health: 'down',
  },
  {
    id: 'docs',
    name: 'Docs',
    domain: 'docs.test',
    target: 'http://127.0.0.1:4321',
    https: true,
    enabled: true,
    favorite: false,
    health: 'ready',
  },
];

export const emptyDraft = { name: '', domain: '', target: '', https: true };

const normalizedDomain = value => String(value ?? '').trim().toLowerCase().replace(/\.$/, '');

export function normalizeTarget(value) {
  const input = String(value ?? '').trim();
  const fail = error => ({ value: input, error });

  if (!input) return fail('请输入本地服务地址，例如 localhost:5173');
  if (/^https:/i.test(input)) return fail('暂时仅支持 HTTP 本地服务；访问站点时仍可使用 HTTPS');
  if (/[?#]/.test(input)) return fail('目标地址不能包含查询参数或片段');
  if (input.includes('@')) return fail('目标地址不能包含用户名或密码');

  const address = /^\d+$/.test(input) ? `127.0.0.1:${input}` : input;
  // Check the supplied host before URL normalization can accept alternate IP forms.
  const match = /^(?:http:\/\/)?(localhost|127\.0\.0\.1|\[::1\])(?::(\d+))?\/?$/i.exec(address);

  if (!match) return fail('请输入本机 HTTP 地址，仅支持 localhost、127.0.0.1 或 [::1]，不包含路径');

  const host = match[1].toLowerCase();
  const port = match[2] === undefined ? 80 : Number(match[2]);
  if (!Number.isInteger(port) || port < 1 || port > 65535) return fail('端口必须是 1 到 65535 之间的整数');

  return { value: `http://${host}:${port}`, error: '' };
}

function isDomainValid(domain) {
  if (domain.length > 253 || !domain.includes('.')) return false;
  const labels = domain.split('.');
  if (!labels.every(label => label.length <= 63 && /^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$/.test(label))) return false;

  try {
    // URL parsing also catches abbreviated, hexadecimal and octal IPv4 forms.
    return !/^\d+\.\d+\.\d+\.\d+$/.test(new URL(`http://${domain}`).hostname);
  } catch {
    return false;
  }
}

export function validateDraft(draft, sites = [], excludeId) {
  const name = String(draft.name ?? '').trim();
  const domain = normalizedDomain(draft.domain);
  const target = normalizeTarget(draft.target);
  const errors = {};

  if (!name) errors.name = '给这个站点取个名字';
  if (!domain) errors.domain = '请输入开发域名，例如 studio.test';
  else if (!isDomainValid(domain)) errors.domain = '请输入完整域名，例如 studio.test；不支持 IP、通配符或中文域名';
  else if (sites.some(site => site.id !== excludeId && normalizedDomain(site.domain) === domain)) errors.domain = '这个域名已被其他站点使用';
  if (target.error) errors.target = target.error;
  else if ([80, 443, 9080, 9443].includes(Number(new URL(target.value).port || 80))) errors.target = '这个端口由 OVO 的入口使用，请选择你的开发服务端口，避免循环转发';

  return {
    valid: Object.keys(errors).length === 0,
    errors,
    value: { name, domain, target: target.value, https: draft.https !== false },
  };
}

export function suggestedDomain(name) {
  const value = String(name ?? '').trim().toLowerCase();
  if (!value || /[^\x00-\x7f]/.test(value)) return '';
  const slug = value.replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 63).replace(/-+$/, '');
  return slug ? `${slug}.test` : '';
}
