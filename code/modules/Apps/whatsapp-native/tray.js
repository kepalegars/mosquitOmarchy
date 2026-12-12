'use strict';


const { app, Tray, Menu, nativeImage } = require('electron');
const { execFileSync, spawn } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const HOME = os.homedir();
const DATA = path.join(HOME, '.local/share/whatsapp-web');
const STATE = path.join(HOME, '.local/state/whatsapp-web');
const PROFILE = path.join(DATA, 'profile');
const EXT = path.join(DATA, 'extension');
const ICON = path.join(__dirname, 'icon.png');
const PIDFILE = path.join(STATE, 'tray.pid');
const CMD = path.join(STATE, 'command');
const URL = 'https://web.whatsapp.com/';
function webappBrowser() {
  if (process.env.WHATSAPP_CHROMIUM) return process.env.WHATSAPP_CHROMIUM;
  const helpers = [
    path.join(HOME, '.local/bin/mosquitomarchy-webapp-browser'),
    'mosquitomarchy-webapp-browser',
  ];
  for (const helper of helpers) {
    try {
      const p = execFileSync(helper, { encoding: 'utf8' }).trim();
      if (p) return p;
    } catch {}
  }
  return '/usr/bin/google-chrome-stable';
}
const CHROMIUM = webappBrowser();
const ARGS = [
  `--app=${URL}`,
  `--user-data-dir=${PROFILE}`,
  '--password-store=basic',
  `--load-extension=${EXT}`,
  `--disable-extensions-except=${EXT}`,
  '--no-first-run',
  '--no-default-browser-check',
  '--hide-crash-restore-bubble',
  '--disable-background-timer-throttling',
  '--disable-backgrounding-occluded-windows',
  '--disable-renderer-backgrounding',
  '--ozone-platform-hint=auto',
  '--enable-features=WaylandWindowDecorations',
  '--enable-wayland-ime',
];

let tray = null;
let quitting = false;
let lastStart = 0;
let launchingUntil = 0;
let noWindowSince = 0;
let pollTimer = null;
let cmdTimer = null;

fs.mkdirSync(STATE, { recursive: true });
fs.mkdirSync(PROFILE, { recursive: true });

function hypr(...args) {
  return execFileSync('hyprctl', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
}

function luaEval(code) {
  return hypr('eval', code);
}

function activeWorkspaceName() {
  try {
    const monitors = JSON.parse(hypr('monitors', '-j'));
    const m = monitors.find(x => x.focused) || monitors[0];
    return String(m?.activeWorkspace?.name || '1');
  } catch {
    return '1';
  }
}

function shellQuote(s) {
  return `'${String(s).replace(/'/g, `'\\''`)}'`;
}

function chromiumRunning() {
  try {
    execFileSync('pgrep', ['-f', '--', `--app=${URL}`], { stdio: 'ignore' });
    return true;
  } catch {
    return false;
  }
}

function findWindow() {
  try {
    const clients = JSON.parse(hypr('clients', '-j'));
    return clients.find(c => {
      const cls = `${c.class || ''} ${c.initialClass || ''}`.toLowerCase();
      const title = `${c.title || ''} ${c.initialTitle || ''}`.toLowerCase();
      return cls.includes('whatsapp') || title.includes('whatsapp');
    }) || null;
  } catch {
    return null;
  }
}

function setMuted(mute) {
  try {
    const inputs = JSON.parse(execFileSync('pactl', ['-f', 'json', 'list', 'sink-inputs'], {
      encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'],
    }));
    for (const si of inputs) {
      const name = String(si.properties?.['application.name'] || '').toLowerCase();
      if (name.includes('whatsapp')) {
        execFileSync('pactl', ['set-sink-input-mute', String(si.index), mute ? '1' : '0'],
          { stdio: 'ignore' });
      }
    }
  } catch {
  }
}

function whatsappMicActive() {
  try {
    const outs = JSON.parse(execFileSync('pactl', ['-f', 'json', 'list', 'source-outputs'], {
      encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'],
    }));
    return outs.some(so => String(so.properties?.['application.name'] || '').toLowerCase().includes('whatsapp'));
  } catch {
    return false;
  }
}

function isFocused(win) {
  if (!win) return false;
  try {
    const cur = JSON.parse(hypr('activewindow', '-j'));
    return String(cur?.address || '') === String(win.address || '');
  } catch {
    return false;
  }
}

function spawnVisible() {
  lastStart = Date.now();
  launchingUntil = lastStart + 15000;
  noWindowSince = 0;
  const child = spawn(CHROMIUM, ARGS, {
    env: { ...process.env, PULSE_PROP: 'application.name=WhatsApp' },
    detached: true,
    stdio: 'ignore',
  });
  child.unref();
  setMuted(false);
}

function luaQuote(s) {
  return JSON.stringify(String(s));
}

function spawnHidden() {
  if (chromiumRunning()) { hideWindow(); return; }
  lastStart = Date.now();
  launchingUntil = lastStart + 15000;
  noWindowSince = 0;
  const cmd = `[workspace special:whatsapp silent] env PULSE_PROP=application.name=WhatsApp ${shellQuote(CHROMIUM)} ${ARGS.map(shellQuote).join(' ')}`;
  try {
    hypr('eval', `hl.dispatch(hl.dsp.exec_cmd(${luaQuote(cmd)}))`);
  } catch {
    spawnVisible();
    return;
  }
  setTimeout(() => setMuted(true), 1500);
}

function showWindow() {
  const win = findWindow();
  if (!win) {
    if (!chromiumRunning()) {
      if (Date.now() < launchingUntil) setTimeout(showWindow, 800);
      else spawnVisible();
    } else {
      setTimeout(showWindow, 800);
    }
    return;
  }
  const ws = String(win.workspace?.name || '');
  const focusWin = () => {
    try {
      luaEval(`hl.dispatch(hl.dsp.focus({ window = ${luaQuote(`address:${win.address}`)} }))`);
    } catch {}
  };
  if (ws.startsWith('special:')) {
    const target = activeWorkspaceName();
    try {
      luaEval(`hl.dispatch(hl.dsp.window.move({ window = ${luaQuote(`address:${win.address}`)}, workspace = ${luaQuote(target)} }))`);
    } catch {}
    setTimeout(focusWin, 250);
  } else {
    focusWin();
  }
  setMuted(false);
}

function hideWindow() {
  const win = findWindow();
  if (!win) return;
  try {
    luaEval(`hl.dispatch(hl.dsp.window.move({ window = ${luaQuote(`address:${win.address}`)}, workspace = "special:whatsapp", follow = false }))`);
  } catch {}
  setMuted(true);
}

function quitApp() {
  if (quitting) return;
  quitting = true;
  killChromium();
  try { fs.unlinkSync(PIDFILE); } catch {}
  app.quit();
}

function killChromium() {
  try { execFileSync('pkill', ['-TERM', '-f', '--', `--app=${URL}`], { stdio: 'ignore' }); } catch {}
}

function poll() {
  if (quitting) return;
  const win = findWindow();
  if (win) {
    noWindowSince = 0;
    const ws = String(win.workspace?.name || '');
    const silent = ws.startsWith('special:whatsapp') || !isFocused(win);
    setMuted(silent && !whatsappMicActive());
    return;
  }
  if (!chromiumRunning()) {
    if (Date.now() > launchingUntil) spawnHidden();
    return;
  }
  if (!noWindowSince) noWindowSince = Date.now();
  if (Date.now() - noWindowSince > 20000 && Date.now() > launchingUntil) {
    noWindowSince = 0;
    killChromium();
    spawnHidden();
  }
}

function readCommand() {
  if (!fs.existsSync(CMD)) return;
  let cmd = '';
  try {
    cmd = fs.readFileSync(CMD, 'utf8').trim();
    fs.unlinkSync(CMD);
  } catch {
    return;
  }
  if (cmd === 'show') showWindow();
  else if (cmd === 'quit') quitApp();
}

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.setName('WhatsApp');
  app.on('second-instance', () => showWindow());
  app.whenReady().then(() => {
    try { fs.writeFileSync(PIDFILE, `${process.pid}\n`); } catch {}

    const createTray = () => {
      try {
        let image = nativeImage.createFromPath(ICON);
        if (image.isEmpty()) image = nativeImage.createEmpty();
        tray = new Tray(image);
        tray.setToolTip('WhatsApp');
        tray.setContextMenu(Menu.buildFromTemplate([
          { label: 'Ouvrir WhatsApp', click: showWindow },
          { label: 'Masquer dans la tray', click: hideWindow },
          { type: 'separator' },
          { label: 'Quitter', click: quitApp },
        ]));
        tray.on('click', showWindow);
        return true;
      } catch {
        tray = null;
        return false;
      }
    };
    if (!createTray()) {
      const retry = setInterval(() => {
        if (quitting) { clearInterval(retry); return; }
        if (createTray()) clearInterval(retry);
      }, 2000);
    }

    if (process.env.WHATSAPP_START_HIDDEN === '1') spawnHidden();
    else showWindow();

    pollTimer = setInterval(poll, 1000);
    cmdTimer = setInterval(readCommand, 400);
  });
}

app.on('before-quit', () => {
  quitting = true;
  if (pollTimer) clearInterval(pollTimer);
  if (cmdTimer) clearInterval(cmdTimer);
  try { fs.unlinkSync(PIDFILE); } catch {}
});
