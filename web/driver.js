// A small, cancellable automation driver for the RubyOS browser hypervisor.
// It injects real keyboard input into individual instances through their
// HostLink screens (desktop.js pressKey), waits for the scenario's apps to
// open, and runs one track per view in parallel. Pause, resume, stop and
// single-stepping are all real: timers are cancelled on pause/stop and no
// input is sent while paused or after stop.

class Cancelled extends Error {
  constructor() {
    super('cancelled');
    this.name = 'Cancelled';
  }
}

const DEFAULT_TIMING = {
  readyTimeoutMs: 60000,
  titleSettleMs: 2600,
  readyPollMs: 100,
  keyGapMs: 80,
  chessSettleMs: 3200,
  checkersSettleMs: 4000,
  miceGapMs: 550,
};

function checkersCoord(index) {
  const row = Math.floor(index / 4);
  const col = row % 2 === 0 ? ((index % 4) * 2) + 1 : (index % 4) * 2;
  return [row, col];
}

function checkersIndex(row, col) {
  if (row < 0 || row > 7 || col < 0 || col > 7) return null;
  if ((row + col) % 2 !== 1) return null;
  return (row * 4) + Math.floor(col / 2);
}

function checkersMoves(index) {
  const [row, col] = checkersCoord(index);
  const candidates = [
    ['left', row, col - 2],
    ['right', row, col + 2],
    ['up', row - 1, col > 0 ? col - 1 : col + 1],
    ['down', row + 1, col > 0 ? col - 1 : col + 1],
  ];
  const out = [];
  for (const [key, nextRow, nextCol] of candidates) {
    const next = checkersIndex(nextRow, nextCol);
    if (next !== null) out.push([key, next]);
  }
  return out;
}

// Shortest sequence of cursor keys from one playable Checkers square to another.
function checkersPath(from, to) {
  if (from === to) return [];
  const previous = new Map([[from, null]]);
  const queue = [from];
  while (queue.length) {
    const here = queue.shift();
    for (const [key, next] of checkersMoves(here)) {
      if (previous.has(next)) continue;
      previous.set(next, [here, key]);
      if (next === to) {
        const keys = [];
        let at = to;
        while (previous.get(at) !== null) {
          const [before, move] = previous.get(at);
          keys.unshift(move);
          at = before;
        }
        return keys;
      }
      queue.push(next);
    }
  }
  return [];
}

function chessCoord(square) {
  return [Math.floor(square / 8), square % 8];
}

function chessPath(from, to) {
  const [fromRank, fromFile] = chessCoord(from);
  const [toRank, toFile] = chessCoord(to);
  const keys = [];
  const fileDelta = toFile - fromFile;
  const rankDelta = toRank - fromRank;
  for (let i = 0; i < Math.abs(fileDelta); i += 1) keys.push(fileDelta < 0 ? 'left' : 'right');
  for (let i = 0; i < Math.abs(rankDelta); i += 1) keys.push(rankDelta < 0 ? 'down' : 'up');
  return keys;
}

function chessSteps(moves, timing) {
  // The computer's reply moves the cursor, so each move first clamps it to a1
  // (arrows clamp at the board edge) and navigates from there.
  const resetCursor = [...Array(8).fill('left'), ...Array(8).fill('down')];
  return moves.map(({ from, to, label }, index) => ({
    label,
    view: 'tablet',
    app: 'Chess',
    async run(ctx) {
      if (index > 0) await ctx.delay(timing.chessSettleMs);
      const keys = [
        ...resetCursor, ...chessPath(0, from), 'enter',
        ...chessPath(from, to), 'enter',
      ];
      await ctx.pressKeys('tablet', keys, timing.keyGapMs);
    },
  }));
}

function checkersSteps(moves, timing) {
  // Checkers' computer reply also changes its cursor. Pressing Up eight times
  // clamps the cursor to the top-left playable square (index 0), a known start.
  const resetCursor = Array(8).fill('up');
  return moves.map(({ from, to, label }, index) => ({
    label,
    view: 'mobile',
    app: 'Checkers',
    async run(ctx) {
      if (index > 0) await ctx.delay(timing.checkersSettleMs);
      const keys = [
        ...resetCursor, ...checkersPath(0, from), 'enter',
        ...checkersPath(from, to), 'enter',
      ];
      await ctx.pressKeys('mobile', keys, timing.keyGapMs);
    },
  }));
}

// A bounded button-mash loop for Byte-Y-Mice. It never sends 'n'/'r', which
// would start a new game and reset the visible progress.
const MICE_KEYS = [
  ['right', 'space', 'left'],
  ['down', 'right', 'j', 'up'],
  ['left', 'space', 'right'],
  ['up', 'd', 'j', 'right'],
  ['s', 'a', 'space', 'w'],
  ['right', 'z', 'down'],
  ['j', 'left', 'space', 'up'],
  ['d', 'w', 'space', 'a'],
  ['right', 'down', 'left', 'space'],
  ['up', 'right', 'j', 'd'],
  ['left', 'space', 'up'],
  ['a', 's', 'j', 'd'],
  ['right', 'z', 'space', 'left'],
  ['down', 'w', 'space'],
  ['right', 'up', 'left', 'j'],
  ['space', 'd', 'a', 's'],
];

function miceSteps(timing) {
  return MICE_KEYS.map((keys, index) => ({
    label: `Byte-Y-Mice: mash ${index + 1}/${MICE_KEYS.length}`,
    view: 'desktop',
    app: 'Byte-Y-Mice',
    async run(ctx) {
      if (index > 0) await ctx.delay(timing.miceGapMs);
      await ctx.pressKeys('desktop', keys, timing.keyGapMs);
    },
  }));
}

function buildGamerTracks(timing) {
  const chessMoves = [
    { from: 12, to: 28, label: 'Chess: e2-e4' },
    { from: 1, to: 18, label: 'Chess: Nb1-c3' },
    { from: 5, to: 26, label: 'Chess: Bf1-c4' },
    { from: 6, to: 21, label: 'Chess: Ng1-f3' },
  ];
  const checkersMoves = [
    { from: 20, to: 16, label: 'Checkers: 20-16' },
    { from: 21, to: 17, label: 'Checkers: 21-17' },
    { from: 22, to: 18, label: 'Checkers: 22-18' },
    { from: 23, to: 19, label: 'Checkers: 23-19' },
  ];
  return [
    { id: 'tablet:chess', view: 'tablet', app: 'Chess', steps: chessSteps(chessMoves, timing) },
    { id: 'mobile:checkers', view: 'mobile', app: 'Checkers', steps: checkersSteps(checkersMoves, timing) },
    { id: 'desktop:mice', view: 'desktop', app: 'Byte-Y-Mice', steps: miceSteps(timing) },
  ];
}

const SCRIPTS = {
  gamer: buildGamerTracks,
};

export function scenarioCanDrive(id) {
  return Object.hasOwn(SCRIPTS, id);
}

export function createScenarioDriver(options) {
  const {
    scenarioId,
    scenario,
    emit,
    onPhase,
    pressKey,
    isDeviceReady,
    getLog,
  } = options;
  const timing = { ...DEFAULT_TIMING, ...(options.timing || {}) };
  const script = SCRIPTS[scenarioId] || null;
  const tracks = script ? script(timing) : [];
  const totalSteps = tracks.reduce((sum, track) => sum + track.steps.length, 0);

  let status = 'idle'; // idle | preparing | running | paused | stopped | complete | failed
  let paused = false;
  let stopped = false;
  let failed = false;
  let completedSteps = 0;
  let lastLabel = '';
  let activeLabels = new Map(); // track id -> label of the step in progress
  let timers = new Set();
  let waiters = new Set();
  let grant = null; // { trackId, resolve }
  let started = false;
  let playStarted = false;
  let stopEmitted = false;

  const trackStates = tracks.map((track) => ({
    ...track,
    index: 0,
    inProgress: false,
    done: false,
    currentStep: null,
  }));

  function snapshotTiming() {
    return { ...timing };
  }

  function setPhase(phase) {
    try { onPhase?.(phase); } catch { /* fail open */ }
  }

  function safeEmit(type, payload) {
    try { emit(type, payload); } catch { /* fail open */ }
  }

  function wakeWaiters() {
    const list = [...waiters];
    waiters.clear();
    for (const resolve of list) resolve();
  }

  function interruptTimers(reason) {
    for (const entry of [...timers]) isEntryInterrupt(entry, reason);
  }

  function isEntryInterrupt(entry, reason) {
    if (!timers.has(entry)) return;
    timers.delete(entry);
    clearTimeout(entry.timer);
    entry.resolve(reason);
  }

  function checkpoint(trackId) {
    return new Promise((resolve, reject) => {
      const check = () => {
        if (stopped) { reject(new Cancelled()); return; }
        if (!paused) { resolve(); return; }
        if (grant && grant.trackId === trackId) { resolve(); return; }
        waiters.add(check);
      };
      check();
    });
  }

  async function delay(trackId, milliseconds) {
    let remaining = Math.max(0, Number(milliseconds) || 0);
    while (remaining > 0) {
      await checkpoint(trackId);
      if (stopped) throw new Cancelled();
      const startedAt = performance.now();
      const outcome = await new Promise((resolve) => {
        const entry = {
          timer: 0,
          resolve,
        };
        entry.timer = setTimeout(() => {
          timers.delete(entry);
          resolve('done');
        }, remaining);
        timers.add(entry);
      });
      const elapsed = performance.now() - startedAt;
      remaining = Math.max(0, remaining - elapsed);
      if (outcome === 'stop') throw new Cancelled();
      if (outcome === 'pause') continue;
      if (outcome === 'done') break;
    }
    await checkpoint(trackId);
  }

  async function pressKeys(trackId, view, keys, gapMs) {
    for (const key of keys) {
      await checkpoint(trackId);
      if (stopped) throw new Cancelled();
      try { pressKey(view, key); } catch { /* fail open */ }
      if (gapMs > 0) await delay(trackId, gapMs);
    }
  }

  function logHasApp(view, app, log) {
    if (!app || !log) return false;
    if (log.includes(`share: the link opens ${app}`)) return true;
    if (app === 'Code' && log.includes('share: opened ')) return true;
    return false;
  }

  async function waitForReady() {
    const deadline = performance.now() + timing.readyTimeoutMs;
    const appReady = new Set();
    while (true) {
      if (stopped) throw new Cancelled();
      const views = Array.isArray(scenario?.views) ? scenario.views : [];
      let devicesReady = true;
      let appsReady = true;
      for (const view of views) {
        if (!isDeviceReady(view)) devicesReady = false;
        const app = scenario?.apps?.[view];
        if (app && !appReady.has(view)) {
          let log = '';
          try { log = getLog(view) || ''; } catch { /* fail open */ }
          if (logHasApp(view, app, log)) appReady.add(view);
          else appsReady = false;
        }
      }
      if (devicesReady && appsReady) break;
      if (performance.now() >= deadline) {
        const missing = views.filter((view) => {
          const app = scenario?.apps?.[view];
          return !isDeviceReady(view) || (app && !appReady.has(view));
        });
        throw new Error(`Timed out waiting for ${missing.join(', ') || 'devices'} to open`);
      }
      await delay(null, timing.readyPollMs);
    }
    // The apps' Start screens are dismissed by instance.js 400 ms after the
    // share link log line; wait for the fade-out/fade-in to finish.
    await delay(null, timing.titleSettleMs);
  }

  function currentStepLabel() {
    if (activeLabels.size) return [...activeLabels.values()].join(' · ');
    const next = trackStates.find((track) => !track.done && track.index < track.steps.length);
    if (next) return next.steps[next.index].label;
    return lastLabel;
  }

  function clearGrant(trackId) {
    if (grant && grant.trackId === trackId) {
      const { resolve } = grant;
      grant = null;
      resolve(true);
    }
  }

  async function runStep(track, step, stepNumber) {
    const trackId = track.id;
    track.inProgress = true;
    track.currentStep = step;
    activeLabels.set(trackId, step.label);
    safeEmit('step:begin', {
      scenarioId,
      view: step.view ?? track.view,
      app: step.app ?? track.app,
      stepIndex: completedSteps,
      stepCount: totalSteps,
      label: step.label,
    });
    try {
      const ctx = {
        delay: (milliseconds) => delay(trackId, milliseconds),
        pressKeys: (view, keys, gapMs) => pressKeys(trackId, view, keys, gapMs),
      };
      await step.run(ctx);
    } finally {
      activeLabels.delete(trackId);
      track.inProgress = false;
      track.currentStep = null;
    }
    if (stopped) throw new Cancelled();
    completedSteps += 1;
    lastLabel = step.label;
    track.index += 1;
    safeEmit('step:complete', {
      scenarioId,
      view: step.view ?? track.view,
      app: step.app ?? track.app,
      stepIndex: completedSteps,
      stepCount: totalSteps,
      label: step.label,
    });
    clearGrant(trackId);
  }

  async function runTrack(track) {
    while (!stopped && track.index < track.steps.length) {
      await checkpoint(track.id);
      if (stopped) throw new Cancelled();
      const step = track.steps[track.index];
      await runStep(track, step);
    }
    track.done = true;
  }

  async function run() {
    try {
      setPhase('booting');
      await waitForReady();
      if (stopped) return;
      playStarted = true;
      safeEmit('play:start', {
        scenarioId,
        name: scenario?.name ?? null,
        views: scenario?.views ?? [],
        apps: scenario?.apps ?? {},
        stepCount: totalSteps,
      });
      status = 'running';
      setPhase('driving');
      await Promise.all(trackStates.map((track) => runTrack(track)));
      if (stopped) return;
      status = 'complete';
      safeEmit('scenario:complete', {
        scenarioId,
        name: scenario?.name ?? null,
        stepIndex: completedSteps,
        stepCount: totalSteps,
      });
      setPhase('complete');
    } catch (error) {
      if (error instanceof Cancelled || stopped) return;
      status = 'failed';
      failed = true;
      throw error;
    }
  }

  let runPromise = null;

  const driver = {
    scenarioId,
    scenarioName: scenario?.name ?? null,
    totalSteps,
    start() {
      if (started) return runPromise;
      started = true;
      runPromise = run().catch((error) => {
        status = 'failed';
        failed = true;
        safeEmit('scenario:error', { scenarioId, message: String(error?.message ?? error) });
        setPhase('failed');
      });
      return runPromise;
    },
    pause() {
      if (stopped || failed || status === 'complete') return false;
      if (!started || status === 'idle') return false;
      if (paused) return false;
      paused = true;
      status = 'paused';
      interruptTimers('pause');
      safeEmit('play:pause', {
        scenarioId,
        stepIndex: completedSteps,
        stepCount: totalSteps,
        label: currentStepLabel(),
      });
      setPhase('paused');
      return true;
    },
    resume() {
      if (stopped || failed || status === 'complete') return false;
      if (!started || !paused) return false;
      paused = false;
      grant = null;
      status = playStarted ? 'running' : 'preparing';
      wakeWaiters();
      safeEmit('play:resume', {
        scenarioId,
        stepIndex: completedSteps,
        stepCount: totalSteps,
        label: currentStepLabel(),
      });
      setPhase(playStarted ? 'driving' : 'booting');
      return true;
    },
    stop(reason = 'stopped') {
      if (stopped || status === 'complete' || failed) return false;
      if (!started && status === 'idle') return false;
      stopped = true;
      paused = false;
      status = 'stopped';
      if (grant) {
        const { resolve } = grant;
        grant = null;
        resolve(false);
      }
      interruptTimers('stop');
      wakeWaiters();
      if (!stopEmitted) {
        stopEmitted = true;
        safeEmit('play:stop', {
          scenarioId,
          reason,
          stepIndex: completedSteps,
          stepCount: totalSteps,
        });
        setPhase('stopped');
      }
      return true;
    },
    async step() {
      if (stopped || failed || status === 'complete' || !started) return false;
      // Single-stepping pauses a running driver, then lets exactly one step
      // (including finishing one that was interrupted mid-step) complete.
      if (!paused) this.pause();
      if (stopped || failed || status === 'complete') return false;

      let track = trackStates.find((candidate) => candidate.inProgress);
      if (!track) track = trackStates.find((candidate) => !candidate.done && candidate.index < candidate.steps.length);
      if (!track) return false;

      const before = completedSteps;
      const done = new Promise((resolve) => {
        grant = { trackId: track.id, resolve };
      });
      wakeWaiters();
      const completed = await done;
      return completed && completedSteps > before;
    },
    getState() {
      const phase = stopped ? 'stopped'
        : failed ? 'failed'
          : status === 'complete' ? 'complete'
            : status === 'idle' ? 'idle'
              : paused ? 'paused'
                : status === 'running' ? 'driving'
                  : 'booting';
      return {
        phase,
        paused,
        stepIndex: completedSteps,
        stepCount: totalSteps,
        stepLabel: currentStepLabel(),
        timing: snapshotTiming(),
      };
    },
    wait() {
      return runPromise || Promise.resolve();
    },
  };

  return driver;
}
