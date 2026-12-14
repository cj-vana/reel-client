#!/usr/bin/env node
/**
 * Multi-device hardware emulator and visual QA runner for Reel.
 *
 * Emulates and checks Reel across supported hardware form factors:
 * - Web: Desktop (1440x900), Widescreen (1920x1080), Tablet (820x1180), Mobile (390x844)
 * - LG webOS TV: 1080p and 720p (PalmSystem/webOSSystem shim, Magic Remote keycodes,
 *   virtual IME keyboardStateChange, staged webos-package bundle)
 * - Samsung Tizen TV: 1080p (tizen.tvinputdevice, tizen.application, webapis.appcommon
 *   shims, Samsung Back keycode 10009, staged Tizen adapter bundle)
 * - Desktop (Electron), Apple simulators (iPhone, iPhone Duo, iPad, Apple TV via simctl),
 *   and Roku (BrightScript SceneGraph harness)
 *
 * Usage:
 *   node scripts/emulate-devices.mjs --devices=web,webos,tizen --out=.cache/emulator-captures
 *   node scripts/emulate-devices.mjs --devices=webos-1080 --interactive
 *   node scripts/emulate-devices.mjs --list
 */
import { createRequire } from 'node:module';
import { spawn, execFileSync } from 'node:child_process';
import { access, mkdir, writeFile } from 'node:fs/promises';
import { resolve, join, sep } from 'node:path';
import { pathToFileURL } from 'node:url';

const ROOT = resolve(import.meta.dirname, '..');
const WEB_DIR = resolve(ROOT, 'apps/web');
const TIZEN_DIR = resolve(ROOT, 'apps/tizen');
const DESKTOP_DIR = resolve(ROOT, 'apps/desktop');
const ROKU_DIR = resolve(ROOT, 'apps/roku');

const requireFromWeb = createRequire(resolve(WEB_DIR, 'package.json'));

const DEVICE_PROFILES = {
  'web-desktop': {
    group: 'web',
    kind: 'web',
    label: 'Web Desktop (1440×900)',
    viewport: { width: 1440, height: 900 },
    isMobile: false,
    hasTouch: false
  },
  'web-widescreen': {
    group: 'web',
    kind: 'web',
    label: 'Web Widescreen (1920×1080)',
    viewport: { width: 1920, height: 1080 },
    isMobile: false,
    hasTouch: false
  },
  'web-tablet': {
    group: 'web',
    kind: 'web',
    label: 'Web Tablet (820×1180)',
    viewport: { width: 820, height: 1180 },
    isMobile: false,
    hasTouch: true
  },
  'web-mobile': {
    group: 'web',
    kind: 'web',
    label: 'Web Mobile (390×844)',
    viewport: { width: 390, height: 844 },
    isMobile: true,
    hasTouch: true
  },
  'webos-1080': {
    group: 'webos',
    kind: 'webos',
    label: 'LG webOS TV 1080p (Chromium 87 / Magic Remote)',
    viewport: { width: 1920, height: 1080 },
    deviceInfo: {
      modelName: 'OLED55C2PUA',
      version: '7.3.1',
      versionMajor: 7,
      versionMinor: 3,
      versionDot: 1,
      sdkVersion: '7.3.1',
      screenWidth: 1920,
      screenHeight: 1080,
      uhd: true,
      hdr10: true,
      dolbyVision: true,
      dolbyAtmos: true
    }
  },
  'webos-720': {
    group: 'webos',
    kind: 'webos',
    label: 'LG webOS TV 720p (Chromium 87 / Magic Remote)',
    viewport: { width: 1280, height: 720 },
    deviceInfo: {
      modelName: '32LM6300PLA',
      version: '6.4.0',
      versionMajor: 6,
      versionMinor: 4,
      versionDot: 0,
      sdkVersion: '6.4.0',
      screenWidth: 1280,
      screenHeight: 720,
      uhd: false
    }
  },
  'tizen-1080': {
    group: 'tizen',
    kind: 'tizen',
    label: 'Samsung Tizen TV 1080p (Tizen 7+ Adapter / Remote)',
    viewport: { width: 1920, height: 1080 }
  },
  'desktop-electron': {
    group: 'desktop',
    kind: 'desktop',
    label: 'Desktop App (Electron)'
  },
  'roku-1080': {
    group: 'roku',
    kind: 'roku',
    label: 'Roku TV 1080p (BrightScript SceneGraph Harness)'
  },
  'ios-iphone': {
    group: 'apple',
    kind: 'simctl',
    label: 'iPhone Simulator',
    runtimeFilter: 'iOS-',
    matchDevice: name => /^iPhone/.test(name) && !name.includes('Duo') && !name.includes('Max') && !name.includes('Plus')
  },
  'ios-duo': {
    group: 'apple',
    kind: 'simctl',
    label: 'iPhone Duo Simulator (Foldable Book / Tabletop)',
    runtimeFilter: 'iOS-',
    matchDevice: name => name.includes('Duo')
  },
  'ios-ipad': {
    group: 'apple',
    kind: 'simctl',
    label: 'iPad Pro Simulator',
    runtimeFilter: 'iOS-',
    matchDevice: name => name.includes('iPad Pro')
  },
  'tvos-appletv': {
    group: 'tvos',
    kind: 'simctl',
    label: 'Apple TV 4K Simulator',
    runtimeFilter: 'tvOS-',
    matchDevice: name => name.startsWith('Apple TV 4K') && !name.includes('1080p')
  }
};

function parseArgs(argv) {
  const defaultOut = resolve(ROOT, '.cache/emulator-captures');
  const args = { devices: ['web', 'webos', 'tizen'], out: defaultOut, interactive: false, list: false, usePackagedTv: true };
  for (const item of argv) {
    if (item === '--list') args.list = true;
    else if (item === '--interactive') args.interactive = true;
    else if (item === '--dev-tv') args.usePackagedTv = false;
    else if (item.startsWith('--devices=')) args.devices = item.slice('--devices='.length).split(',').map(v => v.trim()).filter(Boolean);
    else if (item.startsWith('--out=')) {
      const candidate = resolve(ROOT, item.slice('--out='.length));
      if (candidate !== ROOT && !candidate.startsWith(ROOT + sep)) {
        throw new Error('--out must stay inside the repository workspace');
      }
      args.out = candidate;
    }
  }
  const expanded = [];
  for (const token of args.devices) {
    if (token === 'all') expanded.push(...Object.keys(DEVICE_PROFILES));
    else if (Object.hasOwn(DEVICE_PROFILES, token)) expanded.push(token);
    else {
      const grouped = Object.entries(DEVICE_PROFILES).filter(([, spec]) => spec.group === token).map(([key]) => key);
      if (!grouped.length) throw new Error(`Unknown device or group: ${token}`);
      expanded.push(...grouped);
    }
  }
  args.resolved = [...new Set(expanded)];
  return args;
}

function listAppleSimulators() {
  if (process.platform !== 'darwin') return {};
  try {
    const raw = execFileSync('xcrun', ['simctl', 'list', 'devices', 'available', '--json'], { encoding: 'utf8' });
    return JSON.parse(raw).devices ?? {};
  } catch {
    return {};
  }
}

function findSimulator(spec, inventory) {
  const candidates = [];
  for (const [runtime, devices] of Object.entries(inventory)) {
    if (!runtime.includes(spec.runtimeFilter)) continue;
    for (const device of devices) {
      if (device.isAvailable && spec.matchDevice(device.name)) {
        candidates.push({ runtime, name: device.name, state: device.state });
      }
    }
  }
  return candidates.sort((a, b) => b.runtime.localeCompare(a.runtime))[0] ?? null;
}

async function waitForHTTP(url, child, timeoutMs = 20000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (child && child.exitCode !== null) throw new Error(`Process exited early with code ${child.exitCode} while waiting for ${url}`);
    try {
      const res = await fetch(url, { signal: AbortSignal.timeout(800) });
      if (res.ok) return;
    } catch { /* retry */ }
    await new Promise(r => setTimeout(r, 150));
  }
  throw new Error(`Timed out waiting for ${url}`);
}

async function ensureWebFixtures() {
  const sample = resolve(WEB_DIR, '.cache/fixture/sample.mp4');
  try {
    await access(sample);
  } catch {
    execFileSync(process.execPath, [resolve(WEB_DIR, 'scripts/prepare-fixtures.mjs')], { cwd: WEB_DIR, stdio: 'inherit' });
  }
}

function stageWebOSPackage() {
  execFileSync(process.execPath, [resolve(WEB_DIR, 'scripts/stage-webos.mjs')], { cwd: WEB_DIR, stdio: 'inherit' });
}

function stageTizenPackage() {
  execFileSync(process.execPath, [resolve(TIZEN_DIR, 'scripts/build.mjs'), '--web-root', WEB_DIR], { cwd: TIZEN_DIR, stdio: 'inherit' });
}

function webOSInitScript() {
  return ({ info }) => {
    const state = { backCalls: 0, stageReady: false, keyboardVisible: false };
    window.__webOSEmulator = {
      state,
      setKeyboardVisibility(visible) {
        state.keyboardVisible = Boolean(visible);
        document.dispatchEvent(new CustomEvent('keyboardStateChange', { detail: { visibility: state.keyboardVisible } }));
      },
      pressMagicKey(keyCode, key = 'Unidentified') {
        const target = document.activeElement || document.body;
        target.dispatchEvent(new KeyboardEvent('keydown', { key, keyCode, which: keyCode, bubbles: true, cancelable: true }));
      }
    };
    window.PalmSystem = {
      identifier: 'app.reelclient.tv',
      deviceInfo: JSON.stringify(info),
      locale: 'en-US',
      stageReady() { state.stageReady = true; },
      activate() {},
      deactivate() {},
      platformBack() { state.backCalls++; }
    };
    window.webOSSystem = window.PalmSystem;
  };
}

function tizenInitScript() {
  return () => {
    const state = { registeredKeys: [], exitCalls: 0, screenSaverState: 1 };
    const supported = [
      { name: 'MediaPlayPause', code: 10252 },
      { name: 'MediaPlay', code: 415 },
      { name: 'MediaPause', code: 19 },
      { name: 'MediaStop', code: 413 },
      { name: 'MediaRewind', code: 412 },
      { name: 'MediaFastForward', code: 417 }
    ];
    window.__tizenEmulator = {
      state,
      pressRemoteKey(keyCode, key = 'Unidentified') {
        const target = document.activeElement || document.body;
        target.dispatchEvent(new KeyboardEvent('keydown', { key, keyCode, which: keyCode, bubbles: true, cancelable: true }));
      }
    };
    window.tizen = {
      tvinputdevice: {
        getSupportedKeys: () => supported.slice(),
        registerKey(name) { if (!state.registeredKeys.includes(name)) state.registeredKeys.push(name); },
        unregisterKey(name) { state.registeredKeys = state.registeredKeys.filter(k => k !== name); }
      },
      application: {
        getCurrentApplication: () => ({
          exit() { state.exitCalls++; }
        })
      }
    };
    window.webapis = {
      appcommon: {
        AppCommonScreenSaverState: { SCREEN_SAVER_ON: 1, SCREEN_SAVER_OFF: 0 },
        setScreenSaver(value, onSuccess) {
          state.screenSaverState = value;
          if (typeof onSuccess === 'function') onSuccess();
        }
      }
    };
  };
}

async function waitForArtwork(page) {
  await page.waitForTimeout(350);
  await page.evaluate(async () => {
    const images = Array.from(document.querySelectorAll('img'));
    await Promise.all(images.map(img => img.complete ? Promise.resolve() : new Promise(r => {
      const timer = setTimeout(r, 1500);
      img.addEventListener('load', () => { clearTimeout(timer); r(); }, { once: true });
      img.addEventListener('error', () => { clearTimeout(timer); r(); }, { once: true });
    })));
  });
}

async function checkLayoutHealth(page, screenName) {
  return page.evaluate(screen => {
    const overflowX = document.documentElement.scrollWidth > window.innerWidth + 1;
    const focused = document.activeElement;
    let focusClipped = false;
    if (focused && focused !== document.body && focused.id !== 'content' && focused.tagName !== 'VIDEO') {
      const r = focused.getBoundingClientRect();
      const s = getComputedStyle(focused);
      const outset = s.outlineStyle === 'none' ? 0 : Math.max(0, (parseFloat(s.outlineWidth) || 0) + (parseFloat(s.outlineOffset) || 0));
      if (r.width > 0 && r.height > 0) {
        focusClipped = r.top - outset < -1 || r.bottom + outset > window.innerHeight + 1 || r.left - outset < -1 || r.right + outset > window.innerWidth + 1;
      }
    }
    return {
      screen,
      viewport: { width: window.innerWidth, height: window.innerHeight },
      scrollWidth: document.documentElement.scrollWidth,
      overflowX,
      focusClipped,
      title: document.querySelector('h1')?.textContent?.trim() ?? ''
    };
  }, screenName);
}

async function openNavTab(page, name) {
  const destination = page.locator('#rail').getByRole('button', { name, exact: true });
  if (!(await destination.isVisible())) {
    const more = page.getByRole('button', { name: 'More', exact: true });
    if (await more.isVisible()) await more.click();
  }
  await destination.click();
}

async function runBrowserEmulator(deviceKey, spec, outDir, fixtureUrl, appUrl, interactive) {
  const { chromium } = requireFromWeb('@playwright/test');
  const deviceOut = join(outDir, deviceKey);
  await mkdir(deviceOut, { recursive: true });
  const browser = await chromium.launch({
    headless: !interactive,
    args: ['--autoplay-policy=no-user-gesture-required']
  });
  const isTV = spec.kind === 'webos' || spec.kind === 'tizen';
  const errors = [];
  const checks = [];
  try {
    const context = await browser.newContext({
      viewport: spec.viewport,
      isMobile: spec.isMobile ?? false,
      hasTouch: spec.hasTouch ?? false
    });
    const page = await context.newPage();
    page.on('pageerror', err => errors.push(`pageerror: ${err.message}`));
    page.on('console', msg => { if (msg.type() === 'error') errors.push(`console.error: ${msg.text()}`); });

    if (spec.kind === 'webos') {
      await page.addInitScript(webOSInitScript(), { info: spec.deviceInfo });
    } else if (spec.kind === 'tizen') {
      await page.route('**/$WEBAPIS/**', route => route.fulfill({ status: 200, contentType: 'application/javascript', body: '' }));
      await page.addInitScript(tizenInitScript());
    }

    await fetch(`${fixtureUrl}/qa/reset`, { method: 'POST' });
    await page.goto(appUrl, { waitUntil: 'domcontentloaded' });
    await page.waitForSelector(isTV ? '[data-tv-field="server"]' : '#connect-form');
    await waitForArtwork(page);
    checks.push(await checkLayoutHealth(page, 'connect'));
    await page.screenshot({ path: join(deviceOut, '01-connect.png') });

    if (isTV) {
      const submitTVEntry = async (field, value, simulateWebOSKeyboard = false) => {
        await page.locator(`[data-tv-field="${field}"]`).click();
        if (simulateWebOSKeyboard) await page.evaluate(() => window.__webOSEmulator.setKeyboardVisibility(true));
        await page.locator('#tv-entry-input').fill(value);
        if (simulateWebOSKeyboard) await page.evaluate(() => window.__webOSEmulator.setKeyboardVisibility(false));
        if (spec.kind === 'tizen') {
          await page.evaluate(() => window.__tizenEmulator.pressRemoteKey(65376, 'Done'));
        } else {
          await page.keyboard.press('Enter');
        }
        await page.waitForSelector('#tv-entry-editor', { state: 'detached' });
      };
      await submitTVEntry('server', fixtureUrl, spec.kind === 'webos');
      await submitTVEntry('username', `emu-${deviceKey}`);
      await submitTVEntry('password', 'demo');
    } else {
      await page.getByLabel('Server address', { exact: true }).fill(fixtureUrl);
      await page.getByLabel('Username', { exact: true }).fill(`emu-${deviceKey}`);
      await page.getByLabel('Password', { exact: true }).fill('demo');
    }
    await page.getByRole('button', { name: 'Sign in', exact: true }).click();
    await page.waitForSelector('.hero h1');
    await waitForArtwork(page);

    if (isTV) {
      await page.locator('.hero .button.primary').first().focus();
    }
    checks.push(await checkLayoutHealth(page, 'home'));
    await page.screenshot({ path: join(deviceOut, '02-home.png') });

    // Library view
    await openNavTab(page, 'Library');
    await page.waitForSelector('.browse-grid .browse-card');
    await waitForArtwork(page);
    if (isTV) {
      await page.locator('.browse-grid .browse-card').first().focus();
    }
    checks.push(await checkLayoutHealth(page, 'library'));
    await page.screenshot({ path: join(deviceOut, '03-library.png') });

    // Movie detail view & playback
    await openNavTab(page, 'Home');
    await page.waitForSelector('.hero h1');
    await page.locator('.hero').getByRole('button', { name: 'Details', exact: true }).click();
    await page.waitForSelector('.detail-intro h1');
    await waitForArtwork(page);
    checks.push(await checkLayoutHealth(page, 'movie-detail'));
    await page.screenshot({ path: join(deviceOut, '04-movie-detail.png') });

    // Video player
    await page.locator('.detail-intro [data-action="play"]').click();
    await page.waitForFunction(() => {
      const v = document.querySelector('#video');
      return v && v.currentTime > 0.25;
    }, { timeout: 15000 });
    await page.waitForTimeout(250);
    checks.push(await checkLayoutHealth(page, 'player'));
    await page.screenshot({ path: join(deviceOut, '05-player.png') });

    // Close player with authentic platform back action
    if (spec.kind === 'webos') {
      await page.evaluate(() => window.__webOSEmulator.pressMagicKey(461, 'BrowserBack'));
    } else if (spec.kind === 'tizen') {
      await page.evaluate(() => window.__tizenEmulator.pressRemoteKey(10009, 'XF86Back'));
    } else {
      await page.getByRole('button', { name: 'Close player', exact: true }).click();
    }
    await page.waitForSelector('#player', { state: 'hidden' });

    // Settings
    await openNavTab(page, 'Settings');
    await page.waitForSelector('.settings-grid');
    checks.push(await checkLayoutHealth(page, 'settings'));
    await page.screenshot({ path: join(deviceOut, '06-settings.png') });

    if (interactive) {
      console.log(`[${deviceKey}] Interactive emulator open. Press Ctrl+C to exit.`);
      await new Promise(() => {});
    }

    const failedLayout = checks.filter(c => c.overflowX || c.focusClipped);
    return {
      device: deviceKey,
      label: spec.label,
      status: errors.length === 0 && failedLayout.length === 0 ? 'passed' : 'issues',
      errors,
      checks,
      capturesDir: deviceOut
    };
  } finally {
    await browser.close();
  }
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.list) {
    const inventory = listAppleSimulators();
    console.log('Available Reel hardware emulator profiles:\n');
    for (const [key, spec] of Object.entries(DEVICE_PROFILES)) {
      let extra = '';
      if (spec.kind === 'simctl') {
        const sim = findSimulator(spec, inventory);
        extra = sim ? ` [Simulator: ${sim.name}]` : ' [Simulator unavailable]';
      }
      console.log(`  ${key.padEnd(17)} (${spec.group.padEnd(7)})  ${spec.label}${extra}`);
    }
    return;
  }

  await mkdir(args.out, { recursive: true });
  const results = [];
  const children = [];

  const needsBrowser = args.resolved.some(k => ['web', 'webos', 'tizen'].includes(DEVICE_PROFILES[k].kind));
  const needsWebOS = args.resolved.some(k => ['webos', 'tizen'].includes(DEVICE_PROFILES[k].kind));
  const needsTizen = args.resolved.some(k => DEVICE_PROFILES[k].kind === 'tizen');

  const cleanup = () => {
    for (const child of children) {
      try { child.kill('SIGTERM'); } catch { /* ignore */ }
    }
  };
  process.on('SIGINT', () => { cleanup(); process.exit(130); });
  process.on('SIGTERM', () => { cleanup(); process.exit(143); });

  try {
    const fixtureUrl = 'http://127.0.0.1:18871';
    const webUrl = 'http://127.0.0.1:18870';
    let webosUrl = webUrl;
    let tizenUrl = webUrl;

    if (needsBrowser) {
      await ensureWebFixtures();
      if (needsWebOS && args.usePackagedTv) {
        stageWebOSPackage();
        webosUrl = pathToFileURL(resolve(WEB_DIR, 'webos-package/index.html')).toString();
      }
      if (needsTizen && args.usePackagedTv) {
        stageTizenPackage();
        tizenUrl = pathToFileURL(resolve(TIZEN_DIR, '.cache/stage/launch.html')).toString();
      }
      const fixture = spawn(process.execPath, [resolve(WEB_DIR, 'scripts/fixture-server.mjs')], {
        cwd: WEB_DIR,
        env: { ...process.env, REEL_FIXTURE_PORT: '18871', REEL_FIXTURE_MEDIA: resolve(WEB_DIR, '.cache/fixture') },
        stdio: 'ignore'
      });
      children.push(fixture);
      await waitForHTTP(`${fixtureUrl}/System/Info/Public`, fixture);

      const vite = spawn(process.execPath, [resolve(WEB_DIR, 'node_modules/vite/bin/vite.js'), '--host', '127.0.0.1', '--port', '18870', '--strictPort'], {
        cwd: WEB_DIR,
        stdio: 'ignore'
      });
      children.push(vite);
      await waitForHTTP(`${webUrl}/`, vite);
    }

    const inventory = args.resolved.some(k => DEVICE_PROFILES[k].kind === 'simctl') ? listAppleSimulators() : {};

    for (const key of args.resolved) {
      const spec = DEVICE_PROFILES[key];
      if (spec.kind === 'web' || spec.kind === 'webos' || spec.kind === 'tizen') {
        const targetUrl = spec.kind === 'tizen' ? tizenUrl : spec.kind === 'webos' ? webosUrl : webUrl;
        console.log(`→ Emulating ${spec.label}...`);
        const res = await runBrowserEmulator(key, spec, args.out, fixtureUrl, targetUrl, args.interactive);
        results.push(res);
        console.log(`  [${res.status.toUpperCase()}] ${res.checks.length} screens captured to ${res.capturesDir}`);
        if (res.errors.length) console.log(`    errors: ${res.errors.join(' | ')}`);
        const badChecks = res.checks.filter(c => c.overflowX || c.focusClipped);
        if (badChecks.length) console.log(`    layout: ${JSON.stringify(badChecks)}`);
      } else if (spec.kind === 'simctl') {
        const sim = findSimulator(spec, inventory);
        if (!sim) {
          results.push({ device: key, label: spec.label, status: 'unavailable' });
          console.log(`  [UNAVAILABLE] ${spec.label}`);
        } else {
          results.push({ device: key, label: spec.label, status: 'ready', simulator: sim });
          console.log(`  [READY] ${spec.label} -> ${sim.name} (run scripts/ci-xcode.py)`);
        }
      } else if (spec.kind === 'desktop') {
        results.push({ device: key, label: spec.label, status: 'ready', appDir: DESKTOP_DIR });
        console.log(`  [READY] ${spec.label} (run npm run build && npm test in apps/desktop)`);
      } else if (spec.kind === 'roku') {
        results.push({ device: key, label: spec.label, status: 'ready', appDir: ROKU_DIR });
        console.log(`  [READY] ${spec.label} (run npm run check && npm test in apps/roku)`);
      }
    }

    const summaryPath = join(args.out, 'summary.json');
    await writeFile(summaryPath, JSON.stringify({ recordedAt: new Date().toISOString(), results }, null, 2) + '\n');
    console.log(`\nEmulator summary written to ${summaryPath}`);
    if (results.some(r => r.status === 'issues')) process.exitCode = 1;
  } finally {
    cleanup();
  }
}

void main().catch(err => { console.error(err); process.exit(1); });
