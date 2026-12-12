// Boots the WebAssembly port in a headless browser and uses it a little:
//   node test/browser_smoke.js SITE   (SITE: what wasm/build.sh or web/assemble.sh made)
// The desktop has to come up, the network has to get its address from the
// page, the Ruby prompt has to answer, and a file has to survive a reload. What happens inside is read from the kernel's log, which
// the page shows: Serial.log writes there.
const { spawn } = require('node:child_process');
const path = require('node:path');
const { chromium } = require('playwright');

const SITE = process.argv[2];
const PORT = 8937;
const URL = `http://127.0.0.1:${PORT}/?disk=new`;
const TERMINAL_ICON = [66, 46]; // on the 1280x720 screen
const WAIT_MS = 60000;

async function desktopUp(page) {
  await page.waitForFunction(() => window.rubyosDesktopUp && window.rubyosDesktopUp(), null, { timeout: WAIT_MS });
  await page.waitForTimeout(500);
}

async function openPrompt(page) {
  const box = await page.locator('#screen').boundingBox();
  const [x, y] = TERMINAL_ICON;
  await page.mouse.dblclick(box.x + ((x * box.width) / 1280), box.y + ((y * box.height) / 720));
  await page.waitForTimeout(700);
  await page.keyboard.type('irb\n', { delay: 20 });
}

async function logged(page, text) {
  await page.waitForFunction((wanted) => document.getElementById('log').textContent.includes(wanted), text,
    { timeout: WAIT_MS });
  console.log(`ok: ${text}`);
}

async function run() {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1340, height: 900 } });
  page.on('pageerror', (error) => { throw error; });

  await page.goto(URL);
  await desktopUp(page);
  await logged(page, 'New disk formatted');
  await logged(page, 'net: address 10.0.2.15');
  await openPrompt(page);
  await page.keyboard.type('Serial.log("six times seven is #{6 * 7}")\n', { delay: 20 });
  await logged(page, 'six times seven is 42');
  await page.keyboard.type('files["smoke.txt"] = "kept"\n', { delay: 20 });
  await page.waitForTimeout(2000); // the disk task writes it, the page stores the disk

  await page.goto(URL.replace('?disk=new', ''));
  await desktopUp(page);
  await logged(page, 'On disk');
  await openPrompt(page);
  await page.keyboard.type('Serial.log("smoke.txt was #{files["smoke.txt"]}")\n', { delay: 20 });
  await logged(page, 'smoke.txt was kept');
  await browser.close();
}

const server = spawn('python3', [path.join(__dirname, '..', 'web', 'serve.py'), SITE, String(PORT)], { stdio: 'ignore' });
setTimeout(() => run().then(() => server.kill(), (error) => {
  server.kill();
  console.error(`FAILED: ${error.message}`);
  process.exit(1);
}), 1000);
