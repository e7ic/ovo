const iconRoot = '/assets/icons/v1';

// Generated PNG assets are the single source for every pictographic icon.
// Button labels and adjacent text carry meaning for assistive technology.
export function GeneratedIcon({ name, size = 24, className = '', weight, style, ...props }) {
  return <img
    {...props}
    src={`${iconRoot}/${name}.png${name === 'gateway' ? '?revision=router-3' : name === 'docs' ? '?revision=filled-2-approved' : ''}`}
    alt=""
    aria-hidden="true"
    draggable="false"
    width={size}
    height={size}
    className={`generated-icon icon-${name} ${className}`.trim()}
    style={{ '--icon-size': typeof size === 'number' ? `${size}px` : size, ...style }}
  />;
}

function icon(name, defaultClassName = '') {
  return function Icon({ className = '', ...props }) {
    return <GeneratedIcon {...props} name={name} className={`${defaultClassName} ${className}`.trim()} />;
  };
}

export const ArrowClockwise = icon('refresh');
export const ArrowLeft = icon('arrow-right', 'icon-flipped');
export const ArrowRight = icon('arrow-right');
export const ArrowSquareOut = icon('open');
export const Check = icon('success');
export const CheckCircle = icon('success');
export const Copy = icon('copy');
export const GearSix = icon('settings');
export const Globe = icon('globe');
export const Info = icon('info');
export const Link = icon('link');
export const LockKey = icon('lock');
export const MagnifyingGlass = icon('search');
export const Pause = icon('pause');
export const Play = icon('play');
export const Plus = icon('add');
export const ShieldCheck = icon('gateway');
export const Star = icon('favorite');
export const TerminalWindow = icon('terminal');
export const WarningCircle = icon('warning');
export const X = icon('close');
export const OvoIcon = icon('ovo');

export function SiteIcon({ siteId, ...props }) {
  return <GeneratedIcon {...props} name={['studio', 'api', 'docs'].includes(siteId) ? siteId : 'globe'} />;
}

// A status indicator is deliberately a CSS dot, rather than a pictogram.
export function Circle({ size = 6, className = '', weight, style }) {
  return <span aria-hidden="true" className={`status-dot ${className}`.trim()} style={{ width: size, height: size, ...style }} />;
}
