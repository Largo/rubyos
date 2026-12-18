// The web hypervisor shell: the explanatory overlay, the 7-option chooser,
// and a dashboard of 1 to 3 independent RubyOS instances fitted to the host
// viewport. Each instance lives in its own worker, memory, canvas and
// input/screen connection (see instance.js).
import { createInstance, VIEWPORTS } from './instance.js';

const ORDER = ['desktop', 'tablet', 'mobile'];
const HEADER = 32; // .frame-header height, also used by the fit calculation
const GAP = 12;
const PADDING = 12;

const workspace = document.getElementById('workspace');
const dashboard = document.getElementById('dashboard');
const about = document.getElementById('about');
const aboutClose = document.getElementById('about-close');
const aboutChoose = document.getElementById('about-choose');
const chooser = document.getElementById('chooser');
const globalLog = document.getElementById('log');
const instanceLogs = document.getElementById('instance-logs');
const focusName = document.getElementById('focus-name');

const frames = new Map();
let active = [];
let currentViews = [];
let focusedView = null;
let generation = 0;
let teardownChain = Promise.resolve();
let resizeQueued = false;

function canonicalize(views) {
  const wanted = new Set(views.map((view) => String(view).trim().toLowerCase()));
  return ORDER.filter((view) => wanted.has(view));
}

function requestedSelection() {
  const params = new URLSearchParams(location.search);
  const views = params.get('views');
  if (views !== null) {
    const selection = canonicalize(views.split(','));
    if (selection.length) return selection;
  }
  const viewport = (params.get('viewport') || '').trim().toLowerCase();
  if (Object.hasOwn(VIEWPORTS, viewport)) return [viewport];
  // Old share links (?app= or #code=, often with ?disk=new) still open desktop directly.
  if (params.has('app') || new URLSearchParams(location.hash.replace(/^#/, '')).has('code')) return ['desktop'];
  return null;
}

function setUrlViews(selection) {
  const params = new URLSearchParams(location.search);
  params.delete('viewport');
  params.set('views', selection.join(','));
  const query = params.toString();
  history.replaceState(null, '', `${query ? `?${query}` : ''}${location.hash}`);
}

function clearViewsUrl() {
  const params = new URLSearchParams(location.search);
  if (!params.has('views') && !params.has('viewport')) return;
  params.delete('views');
  params.delete('viewport');
  const query = params.toString();
  history.replaceState(null, '', `${query ? `?${query}` : ''}${location.hash}`);
}

function updateFocusLabel() {
  if (!focusName) return;
  focusName.textContent = focusedView && VIEWPORTS[focusedView]
    ? `Focused: ${VIEWPORTS[focusedView].name}`
    : 'No frame focused';
}

function setFocused(view) {
  if (!frames.has(view)) return;
  focusedView = view;
  for (const [name, frame] of frames) frame.classList.toggle('focused', name === view);
  updateFocusLabel();
}

function focusedInstance() {
  return active.find((instance) => instance.view === focusedView) || active[0] || null;
}

function updateFrameState(frame, stateEl, state, text) {
  frame.classList.remove('state-booting', 'state-ready', 'state-error');
  frame.classList.add(`state-${state}`);
  stateEl.classList.remove('booting', 'ready', 'error');
  stateEl.classList.add(state);
  stateEl.title = text || '';
  if (state === 'ready') {
    stateEl.textContent = 'Ready';
  } else if (state === 'error') {
    stateEl.textContent = 'Error';
  } else {
    const percent = text?.match(/\d+\s*%/);
    stateEl.textContent = percent ? `Booting ${percent[0]}` : 'Booting…';
  }
}

function createFrame(view) {
  const spec = VIEWPORTS[view];
  const frame = document.createElement('section');
  frame.className = 'instance-frame state-booting';
  frame.dataset.view = view;
  frame.setAttribute('aria-label', `${spec.name} RubyOS instance, ${spec.width} by ${spec.height}`);

  const header = document.createElement('div');
  header.className = 'frame-header';
  const title = document.createElement('span');
  title.className = 'frame-title';
  title.textContent = spec.name;
  const size = document.createElement('span');
  size.className = 'frame-size';
  size.textContent = `${spec.width}×${spec.height}`;
  const focusBadge = document.createElement('span');
  focusBadge.className = 'frame-focus';
  focusBadge.textContent = 'Focused';
  const stateEl = document.createElement('span');
  stateEl.className = 'frame-state booting';
  stateEl.textContent = 'Booting…';
  header.append(title, size, focusBadge, stateEl);

  const body = document.createElement('div');
  body.className = 'frame-body';
  const canvas = document.createElement('canvas');
  canvas.className = 'instance-canvas';
  canvas.dataset.view = view;
  canvas.id = view === 'desktop' ? 'screen' : `screen-${view}`;
  canvas.width = spec.width;
  canvas.height = spec.height;
  canvas.tabIndex = 0;
  canvas.setAttribute('aria-label', `${spec.name} RubyOS screen`);
  const statusEl = document.createElement('div');
  statusEl.className = 'instance-status';
  statusEl.textContent = 'Loading…';
  body.append(canvas, statusEl);
  frame.append(header, body);

  // Clicking/tapping anywhere on the frame focuses its canvas.
  frame.addEventListener('pointerdown', () => {
    setFocused(view);
    canvas.focus({ preventScroll: true });
  }, { capture: true });

  return { frame, canvas, statusEl, stateEl };
}

function createInstanceLog(view) {
  const details = document.createElement('details');
  details.className = 'per-instance-log';
  const summary = document.createElement('summary');
  summary.textContent = `${VIEWPORTS[view].name} kernel log`;
  const pre = document.createElement('pre');
  pre.className = 'instance-log';
  details.append(summary, pre);
  instanceLogs.append(details);
  return pre;
}

function buildLayout(views) {
  if (views.length === 1) return frames.get(views[0]);
  if (views.includes('desktop')) {
    const row = document.createElement('div');
    row.className = 'layout-row';
    row.append(frames.get('desktop'));
    const right = document.createElement('div');
    right.className = 'layout-col';
    for (const view of ['tablet', 'mobile']) {
      if (views.includes(view)) right.append(frames.get(view));
    }
    row.append(right);
    return row;
  }
  // Mobile + Tablet side by side.
  const row = document.createElement('div');
  row.className = 'layout-row';
  for (const view of ['tablet', 'mobile']) {
    if (views.includes(view)) row.append(frames.get(view));
  }
  return row;
}

// One coherent fit calculation for the whole selection. Every frame is scaled
// by the same factor; singles never upscale past 1 CSS pixel per logical pixel.
function fitLayout() {
  if (!currentViews.length) return;
  const availableW = Math.max(0, workspace.clientWidth - PADDING * 2);
  const availableH = Math.max(0, workspace.clientHeight - PADDING * 2);
  const spec = (view) => VIEWPORTS[view];

  let scale;
  if (currentViews.length === 1) {
    const { width, height } = spec(currentViews[0]);
    scale = Math.min(1, availableW / width, (availableH - HEADER) / height);
  } else if (currentViews.includes('desktop')) {
    const desktop = spec('desktop');
    const portraits = currentViews.filter((view) => view !== 'desktop');
    const maxPortraitW = Math.max(...portraits.map((view) => spec(view).width));
    const sumPortraitH = portraits.reduce((sum, view) => sum + spec(view).height, 0);
    const count = portraits.length;
    scale = Math.min(
      1,
      (availableW - GAP) / (desktop.width + maxPortraitW),
      (availableH - HEADER) / desktop.height,
      (availableH - (count * HEADER) - ((count - 1) * GAP)) / sumPortraitH,
    );
  } else {
    const sumW = currentViews.reduce((sum, view) => sum + spec(view).width, 0);
    const maxH = Math.max(...currentViews.map((view) => spec(view).height));
    scale = Math.min(
      1,
      (availableW - (GAP * (currentViews.length - 1))) / sumW,
      (availableH - HEADER) / maxH,
    );
  }
  scale = Math.max(0, scale);

  for (const [view, frame] of frames) {
    const { width, height } = spec(view);
    frame.style.width = `${width * scale}px`;
    frame.style.height = `${HEADER + (height * scale)}px`;
  }
}

function scheduleFit() {
  if (resizeQueued) return;
  resizeQueued = true;
  requestAnimationFrame(() => {
    resizeQueued = false;
    fitLayout();
  });
}

function stopActive() {
  const old = active;
  active = [];
  focusedView = null;
  currentViews = [];
  frames.clear();
  updateFocusLabel();
  const stopping = teardownChain.then(() => Promise.all(old.map((instance) => instance.destroy().catch(() => {}))));
  teardownChain = stopping.catch(() => {});
  return stopping;
}

function showAbout() {
  about.hidden = false;
  chooser.hidden = true;
  if (aboutClose) aboutClose.hidden = active.length === 0;
}

function showChooser() {
  generation += 1; // invalidate any boot still in progress
  stopActive();
  dashboard.replaceChildren();
  instanceLogs.replaceChildren();
  globalLog.textContent = '';
  about.hidden = true;
  chooser.hidden = false;
  clearViewsUrl();
}

async function bootSelection(views, { updateUrl = false } = {}) {
  const selection = canonicalize(views);
  if (!selection.length) {
    showAbout();
    return;
  }
  const token = ++generation;
  if (updateUrl) setUrlViews(selection);
  await teardownChain;
  if (token !== generation) return;

  dashboard.replaceChildren();
  instanceLogs.replaceChildren();
  globalLog.textContent = '';
  frames.clear();
  currentViews = selection;
  focusedView = null;
  updateFocusLabel();
  about.hidden = true;
  chooser.hidden = true;

  const resetDisk = new URLSearchParams(location.search).get('disk') === 'new';
  const instances = [];
  for (const view of selection) {
    const { frame, canvas, statusEl, stateEl } = createFrame(view);
    frames.set(view, frame);
    const logEl = createInstanceLog(view);
    const instance = createInstance(view, {
      canvas,
      statusEl,
      logEl,
      resetDisk,
      onLog: (line) => { globalLog.textContent += `${line}\n`; },
      onState: (state, text) => updateFrameState(frame, stateEl, state, text),
      onFocus: (focused) => setFocused(focused),
    });
    instances.push(instance);
  }
  active = instances;

  dashboard.append(buildLayout(selection));
  fitLayout();

  const initialFocus = selection.includes('desktop') ? 'desktop' : selection[0];
  setFocused(initialFocus);
  focusedInstance()?.focus();

  window.rubyosDesktopUp = () => active.some((instance) => instance.isDesktopUp());
  window.rubyosSoundLevel = () => {
    const chosen = active.find((instance) => instance.view === focusedView) || active[0];
    return chosen ? chosen.soundLevel() : 0;
  };
  window.rubyosViews = () => active.map((instance) => instance.view);
  window.rubyosInstance = (view) => active.find((instance) => instance.view === view);
}

// --- page controls ---

document.getElementById('paste')?.addEventListener('click', async () => {
  const instance = focusedInstance();
  if (!instance) return;
  try {
    instance.paste(await navigator.clipboard.readText());
  } catch {
    instance.notice('The browser did not allow reading the clipboard.', 3000);
  }
});

document.getElementById('fullscreen')?.addEventListener('click', () => {
  const instance = focusedInstance();
  if (!instance) return;
  instance.requestFullscreen().catch((error) => {
    instance.notice(`Full screen is not available: ${error.message ?? error}`, 3000);
  });
});

document.getElementById('info')?.addEventListener('click', () => showAbout());
document.getElementById('experiences')?.addEventListener('click', () => showChooser());
aboutChoose?.addEventListener('click', () => showChooser());
aboutClose?.addEventListener('click', () => {
  if (active.length) about.hidden = true;
  else showAbout();
});

for (const button of document.querySelectorAll('#chooser [data-views]')) {
  button.addEventListener('click', () => {
    const selection = canonicalize(button.dataset.views.split(','));
    if (!selection.length) return;
    bootSelection(selection, { updateUrl: true });
  });
}

window.addEventListener('hashchange', () => {
  const ready = active.filter((instance) => instance.isDesktopUp());
  const target = ready.find((instance) => instance.view === focusedView) || ready[0];
  target?.tellAddress();
});

window.addEventListener('resize', scheduleFit);
document.addEventListener('fullscreenchange', scheduleFit);
if (typeof ResizeObserver === 'function') new ResizeObserver(scheduleFit).observe(workspace);

// --- initial route ---

const initial = requestedSelection();
if (initial) {
  bootSelection(initial, { updateUrl: false });
} else {
  showAbout();
}
