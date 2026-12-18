// The web hypervisor shell: the explanatory overlay, the 7-option chooser,
// and a dashboard of 1 to 3 independent RubyOS instances fitted to the host
// viewport. Each instance lives in its own worker, memory, canvas and
// input/screen connection (see instance.js).
import { createInstance, VIEWPORTS } from './instance.js?v=0.3.1';

const ORDER = ['desktop', 'tablet', 'mobile'];
const ROW_ORDER = ['mobile', 'desktop', 'tablet'];
const HEADER = 32; // .frame-header height, also used by the fit calculation
const GAP = 12;
const PADDING = 12;

const SCENARIOS = {
  gamer: {
    name: 'Gamer',
    views: ['desktop', 'tablet', 'mobile'],
    apps: { desktop: 'Byte-Y-Mice', tablet: 'Chess', mobile: 'Checkers' },
    autoStart: true,
  },
  qa: {
    name: 'QA & Debug',
    views: ['desktop', 'tablet', 'mobile'],
    apps: { desktop: 'Code', tablet: 'X-ray', mobile: 'Checkers' },
    sources: { desktop: { url: 'scenarios/checkers.rb', name: 'checkers.rb' } },
    xray: { tablet: 'Checkers' },
    autoStart: ['mobile'],
  },
  math: {
    name: 'Math Homework',
    views: ['desktop', 'mobile'],
    apps: { desktop: 'Notes', mobile: 'Calculator' },
  },
};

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
let currentLayoutMode = null;
let generation = 0;
let teardownChain = Promise.resolve();
let resizeQueued = false;

// A shared-program address: Code opens the text named without saving or running it.
function sharedCodeAddress(text, name) {
  const bytes = new TextEncoder().encode(text);
  let binary = '';
  for (let i = 0; i < bytes.length; i += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  const encoded = btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  const url = new URL(location.href);
  url.searchParams.delete('app');
  url.hash = `code=${encoded}&name=${encodeURIComponent(name)}`;
  return url.href;
}

function addressWithParam(app, key, value) {
  const url = new URL(location.href);
  url.hash = '';
  url.searchParams.set('app', app);
  url.searchParams.set(key, value);
  return url.href;
}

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

function requestedScenario() {
  const key = new URLSearchParams(location.search).get('scenario');
  return key && Object.hasOwn(SCENARIOS, key) ? key : null;
}

function setUrlViews(selection, scenario = null) {
  const params = new URLSearchParams(location.search);
  params.delete('viewport');
  params.set('views', selection.join(','));
  if (scenario) params.set('scenario', scenario);
  else params.delete('scenario');
  const query = params.toString();
  history.replaceState(null, '', `${query ? `?${query}` : ''}${location.hash}`);
}

function clearViewsUrl() {
  const params = new URLSearchParams(location.search);
  if (!params.has('views') && !params.has('viewport') && !params.has('scenario')) return;
  params.delete('views');
  params.delete('viewport');
  params.delete('scenario');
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

function buildLayout(views, mode) {
  if (views.length === 1) return frames.get(views[0]);
  // On wide screens every frame sits in one row: Mobile | Desktop | Tablet.
  if (mode === 'row') {
    const row = document.createElement('div');
    row.className = 'layout-row';
    for (const view of ROW_ORDER) {
      if (views.includes(view)) row.append(frames.get(view));
    }
    return row;
  }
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
  // Narrow host with Mobile + Tablet: stack with Mobile first.
  const col = document.createElement('div');
  col.className = 'layout-col';
  for (const view of ['mobile', 'tablet']) {
    if (views.includes(view)) col.append(frames.get(view));
  }
  return col;
}

// The scale each layout would get, using the same gaps and frame headers as CSS.
function layoutMetrics(views, availableW, availableH) {
  const spec = (view) => VIEWPORTS[view];
  const rowW = views.reduce((sum, view) => sum + spec(view).width, 0);
  const rowMaxH = Math.max(...views.map((view) => spec(view).height));
  const rowScale = Math.min(
    1,
    (availableW - (GAP * (views.length - 1))) / rowW,
    (availableH - HEADER) / rowMaxH,
  );

  let stackScale;
  if (views.includes('desktop')) {
    const desktop = spec('desktop');
    const portraits = views.filter((view) => view !== 'desktop');
    const maxPortraitW = Math.max(...portraits.map((view) => spec(view).width));
    const sumPortraitH = portraits.reduce((sum, view) => sum + spec(view).height, 0);
    const count = portraits.length;
    stackScale = Math.min(
      1,
      (availableW - GAP) / (desktop.width + maxPortraitW),
      (availableH - HEADER) / desktop.height,
      (availableH - (count * HEADER) - ((count - 1) * GAP)) / sumPortraitH,
    );
  } else {
    const maxW = Math.max(...views.map((view) => spec(view).width));
    const sumH = views.reduce((sum, view) => sum + spec(view).height, 0);
    stackScale = Math.min(
      1,
      availableW / maxW,
      (availableH - (views.length * HEADER) - ((views.length - 1) * GAP)) / sumH,
    );
  }
  return {
    scale: Math.max(0, Math.max(rowScale, stackScale)),
    mode: rowScale >= stackScale ? 'row' : 'stack',
  };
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
  } else {
    const layout = layoutMetrics(currentViews, availableW, availableH);
    scale = layout.scale;
    if (layout.mode !== currentLayoutMode) {
      currentLayoutMode = layout.mode;
      dashboard.replaceChildren(buildLayout(currentViews, layout.mode));
    }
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
  currentLayoutMode = null;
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

async function bootSelection(views, { updateUrl = false, scenario = null } = {}) {
  const selection = canonicalize(views);
  if (!selection.length) {
    showAbout();
    return;
  }
  const token = ++generation;
  if (updateUrl) setUrlViews(selection, scenario);
  await teardownChain;
  if (token !== generation) return;

  dashboard.replaceChildren();
  instanceLogs.replaceChildren();
  globalLog.textContent = '';
  frames.clear();
  currentViews = selection;
  currentLayoutMode = null;
  focusedView = null;
  updateFocusLabel();
  about.hidden = true;
  chooser.hidden = true;

  const resetDisk = new URLSearchParams(location.search).get('disk') === 'new';
  const scenarioSpec = scenario ? SCENARIOS[scenario] : null;

  // A scenario source is fetched once as a shared program (never run).
  const sourceAddresses = {};
  if (scenarioSpec?.sources) {
    for (const [view, source] of Object.entries(scenarioSpec.sources)) {
      try {
        const response = await fetch(source.url, { cache: 'no-store' });
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        sourceAddresses[view] = sharedCodeAddress(await response.text(), source.name);
      } catch (error) {
        console.warn(`Scenario source ${source.url} did not load`, error);
      }
    }
    if (token !== generation) return;
  }

  const instances = [];
  for (const view of selection) {
    const { frame, canvas, statusEl, stateEl } = createFrame(view);
    frames.set(view, frame);
    const logEl = createInstanceLog(view);
    const launchApp = scenarioSpec?.apps?.[view] ?? null;
    let launchAddr = sourceAddresses[view] ?? null;
    if (!launchAddr && scenarioSpec?.xray?.[view] && launchApp === 'X-ray') {
      launchAddr = addressWithParam('X-ray', 'xray', scenarioSpec.xray[view]);
    }
    const autoStart = scenarioSpec?.autoStart === true
      || (Array.isArray(scenarioSpec?.autoStart) && scenarioSpec.autoStart.includes(view));
    const instance = createInstance(view, {
      canvas,
      statusEl,
      logEl,
      resetDisk,
      launchApp,
      launchAddress: launchAddr,
      autoStart,
      onLog: (line) => { globalLog.textContent += `${line}\n`; },
      onState: (state, text) => updateFrameState(frame, stateEl, state, text),
      onFocus: (focused) => setFocused(focused),
    });
    instances.push(instance);
  }
  active = instances;

  const availableW = Math.max(0, workspace.clientWidth - PADDING * 2);
  const availableH = Math.max(0, workspace.clientHeight - PADDING * 2);
  const initialLayout = selection.length === 1
    ? 'single'
    : layoutMetrics(selection, availableW, availableH).mode;
  if (initialLayout !== 'single') currentLayoutMode = initialLayout;
  dashboard.append(buildLayout(selection, initialLayout));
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

for (const button of document.querySelectorAll('#chooser [data-scenario]')) {
  button.addEventListener('click', () => {
    const key = button.dataset.scenario;
    const scenario = SCENARIOS[key];
    if (!scenario) return;
    bootSelection(scenario.views, { updateUrl: true, scenario: key });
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

const initialScenario = requestedScenario();
const initial = initialScenario ? SCENARIOS[initialScenario].views : requestedSelection();
if (initial) {
  bootSelection(initial, { updateUrl: false, scenario: initialScenario });
} else {
  showAbout();
}
